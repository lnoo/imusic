import Foundation
import NowPlaying
import Observation

// MARK: - NowPlayingController（macOS 27 NowPlaying.MediaSession）
// 「正在播放」发布层：把 iMusic 的播放状态交给系统（控制中心、菜单栏实时活动、耳机面板、
// AirPlay 接收端）；命令侧接住系统投递的播放/暂停/切歌/拖进度/循环/随机。
//
// 为什么整体替换旧栈（MPRemoteCommandCenter + MPNowPlayingInfoCenter）：
//   Apple 明确要求 NowPlaying 与 MediaPlayer 的 Now Playing 两套 API 不要在同一进程混用
//   （同一份"正在播放"被两个 owner 写 → 未定义行为）。部署目标已是 27.0，没有兼容负担，
//   所以这里移除全部 MediaPlayer 依赖，单一 owner。
//
// 与旧实现的结构差异（勿回退）：
//   1. 发布面 = 三个 @Observable 属性（content / playbackSnapshot / commands）：
//      框架用 Observation 观察它们，赋值即同步，不再手工拼字典、不再有 push 时序问题。
//   2. 进度靠 timestamp 外推：快照自带 elapsedTime + timestamp，系统自己往前走；
//      不再每个 currentTime tick 都写一次 IPC（旧实现每 tick 推一整个 info 字典）。
//   3. 封面交给系统的 artwork provider 按需拉取（Artwork/ArtworkRepresentation）：
//      不再自建 NSImage + MPMediaItemArtwork，也不再需要"非隔离闭包工厂"去躲
//      MediaPlayer 的后台队列回调——provider 是 @Sendable 且只捕获 Sendable 值。
//   4. 命令闭包在主线程上下文形成，天然 @MainActor 隔离，直接用 PlayerStore；
//      不再需要 Thread.isMainThread + DispatchQueue.main.sync 的 hop 与 assumeIsolated。
//   5. 用 .enabled(...) 表达"这个控件能不能点"，替代返回 MPRemoteCommandHandlerStatus。
//   6. 新增循环/随机模式命令：系统级 repeat/shuffle 直接落到 PlayerStore.mode，
//      与控制中心、耳机、AirPlay 上看到的状态保持同一份真相。
//
// 会话生命周期：有曲目 → 建会话并请求成为应用主会话；清空曲目 → 会话置 nil 撤下条目。
// 另一 App（Music/Spotify）抢走主会话后再播放时重新请求一次，避免"我在播、系统显示别人"。

@Observable @MainActor
final class NowPlayingController: MediaSessionRepresentable {
  static let shared = NowPlayingController()

  /// 会话标识：单个本地会话，固定值（框架用它区分同一 App 的多个会话）
  let id = "imusic.now-playing"

  // MARK: 发布面（框架观察这三项）

  var content: (any MediaContentRepresentable)?
  var playbackSnapshot: MediaPlaybackSnapshot?
  var commands: [MediaCommand] = []

  // MARK: 内部状态

  @ObservationIgnored private weak var player: PlayerStore?
  @ObservationIgnored private var session: MediaSession<NowPlayingController>?
  /// 同名命令去重窗口（系统偶发重复投递一次事件；0.15s 内同键只认第一次）
  @ObservationIgnored private var lastFire: [String: TimeInterval] = [:]
  @ObservationIgnored private var requestingPrimacy = false

  /// content 重建键：曲目 / 时长 / 封面任一变化才重发元数据
  @ObservationIgnored private var contentKey: String?
  /// 上一次快照的基准：MediaPlaybackSnapshot 只有 init 没有读取口，自己记一份用于判断"是否跳变"
  @ObservationIgnored private var pushedState: MediaPlaybackSnapshot.PlaybackState?
  @ObservationIgnored private var pushedElapsed: TimeInterval = 0
  @ObservationIgnored private var pushedAt = Date.distantPast

  // MARK: - 接线

  /// 注册发布层并开始同步（幂等；AppState 启动时调用一次）
  func attach(to player: PlayerStore) {
    guard self.player == nil else { return }
    self.player = player
    publish()
    arm()
  }

  // MARK: - 发布

  /// 重建发布面（曲目元数据 / 播放快照 / 可用命令），并驱动会话生命周期
  private func publish() {
    guard let player else { return }
    guard let song = player.current else {
      endSession()
      return
    }
    publishContent(song, player: player)
    publishSnapshot(player)
    publishCommands(player)
    startSessionIfNeeded(player)
  }

  private func publishContent(_ song: MusicInfo, player: PlayerStore) {
    let key = "\(song.id)|\(player.duration)|\(song.picUrl ?? "-")"
    guard key != contentKey else { return }
    contentKey = key
    content = MusicContent(
      id: song.id,
      songTitle: song.name,
      artistName: song.singer,
      albumName: song.albumName,
      type: .audio,
      duration: player.duration.isFinite && player.duration > 0 ? .finite(player.duration) : nil,
      artwork: Self.artwork(for: song)
    )
  }

  /// 封面 provider：系统按需（并按其需要的尺寸）回调，可能发生在任意线程 → 只捕获 Sendable 值。
  nonisolated private static func artwork(for song: MusicInfo) -> Artwork? {
    guard let raw = song.picUrl,
          let url = URL(string: raw),
          url.scheme?.hasPrefix("http") == true else { return nil }
    return Artwork(id: song.id) { _ in
      let (data, _) = try await URLSession.shared.data(from: url)
      return try ArtworkRepresentation(data: data)
    }
  }

  /// 推到系统的播放快照。只在「状态变化」或「进度真的跳变（用户 seek / 换曲）」时重发，
  /// 其余时刻让系统拿 timestamp 自己外推，避免逐 tick 的 IPC。
  private func publishSnapshot(_ player: PlayerStore) {
    let state: MediaPlaybackSnapshot.PlaybackState
    switch player.playbackState {
    case .idle:
      // 已装载未解析（stage 预装态）：与旧实现一致，对外显示为「暂停」
      state = .paused
    case .loading:
      state = .buffering
    case .ready:
      state = player.isPlaying ? .playing() : .paused
    case .failed:
      state = .paused
    }

    let now = Date()
    // 外推基准取「上一次真正推出去的」快照状态：暂停期间位置不前进，不能按新状态加时间
    let expected = pushedElapsed + (Self.isPlaying(pushedState) ? now.timeIntervalSince(pushedAt) : 0)
    let drifted = !player.currentTime.isFinite
      || abs(player.currentTime - expected) > 1.5
    guard drifted || state != pushedState else { return }

    pushedState = state
    pushedElapsed = player.currentTime.isFinite ? player.currentTime : 0
    pushedAt = now
    playbackSnapshot = MediaPlaybackSnapshot(
      state: state,
      elapsedTime: pushedElapsed,
      timestamp: now
    )
  }

  private static func isPlaying(_ state: MediaPlaybackSnapshot.PlaybackState?) -> Bool {
    guard let state, case .playing = state else { return false }
    return true
  }

  /// 可用命令随状态重建：.enabled(...) 决定系统 UI 上哪些控件可点。
  /// 重建时机由 arm() 的观察项保证（队列/模式/播放态任一变化都会重新走一遍 publish）。
  private func publishCommands(_ player: PlayerStore) {
    let repeatMode = Self.repeatMode(player.mode)
    let shuffleMode: MediaCommand.ShuffleMode = player.mode == .shuffle ? .items : .off
    let canPlay = player.canTogglePlayback
    let canPause = player.isPlaying
    let canNext = player.canGoNext
    let canPrevious = player.canGoPrevious
    let canSeek = player.canSeek

    commands = [
      .play { [weak self] in self?.play() }.enabled(canPlay),
      .pause { [weak self] in self?.pause() }.enabled(canPause),
      .stop { [weak self] in self?.pause() }.enabled(canPause),
      .togglePlayPause { [weak self] in self?.toggle() }.enabled(canPlay || canPause),
      .next { [weak self] in self?.next() }.enabled(canNext),
      .previous { [weak self] in self?.previous() }.enabled(canPrevious),
      .seekToPosition { [weak self] seconds in self?.seek(to: seconds) }.enabled(canSeek),
      .changeRepeatMode(current: repeatMode, supported: [.off, .one, .all]) { [weak self] mode in
        self?.setRepeatMode(mode)
      },
      .changeShuffleMode(current: shuffleMode, supported: [.off, .items]) { [weak self] mode in
        self?.setShuffleMode(mode)
      },
    ]
  }

  // MARK: - 会话生命周期

  private func startSessionIfNeeded(_ player: PlayerStore) {
    if session == nil {
      let session = MediaSession(self)
      self.session = session
      requestPrimacy(force: true)
    } else if player.isPlaying {
      // 播放中却不再是应用主会话（被别的 App 抢走）：重新要回，保证系统显示的是 iMusic
      requestPrimacy(force: false)
    }
  }

  /// 请求成为应用主会话（macOS 上 isSystemPrimary / requestToBecomeSystemPrimary 不可用）
  private func requestPrimacy(force: Bool) {
    guard let session, !requestingPrimacy else { return }
    guard force || !session.isApplicationPrimary else { return }
    requestingPrimacy = true
    Task { [weak self] in
      do {
        try await session.requestToBecomeApplicationPrimary()
      } catch {
        print("[nowplaying] requestToBecomeApplicationPrimary failed:", error)
      }
      self?.requestingPrimacy = false
    }
  }

  /// 无曲目：撤下会话（对齐旧实现把 nowPlayingInfo 置 nil）
  private func endSession() {
    contentKey = nil
    pushedState = nil
    pushedElapsed = 0
    pushedAt = .distantPast
    content = nil
    playbackSnapshot = nil
    commands = []
    session = nil
  }

  // MARK: - 观察（驱动 publish 自续）

  /// 读一遍会改变发布面的属性并注册一次性回调；回调里重新发布后重新武装。
  /// （withObservationTracking 每次只触发一次，必须自续）
  private func arm() {
    guard let player else { return }
    withObservationTracking {
      _ = player.current
      _ = player.playbackState
      _ = player.isPlaying
      _ = player.currentTime
      _ = player.duration
      _ = player.mode
      _ = player.queue
    } onChange: { [weak self] in
      Task { @MainActor in
        self?.publish()
        self?.arm()
      }
    }
  }

  // MARK: - 命令

  /// 同名去重：0.15s 内同键只认第一次
  private func gate(_ name: String) -> Bool {
    let now = ProcessInfo.processInfo.systemUptime
    if let last = lastFire[name], now - last < 0.15 { return false }
    lastFire[name] = now
    return true
  }

  private func play() {
    guard gate("play") else { return }
    player?.togglePlay(true)
  }

  private func pause() {
    guard gate("pause") else { return }
    player?.togglePlay(false)
  }

  private func toggle() {
    guard gate("toggle") else { return }
    player?.toggle()
  }

  private func next() {
    guard gate("next") else { return }
    player?.next()
  }

  private func previous() {
    guard gate("previous") else { return }
    player?.prev()
  }

  /// 系统给的是绝对秒数；PlayerStore.seek 收 0...1 比例
  private func seek(to seconds: TimeInterval) {
    guard let player, seconds.isFinite, player.canSeek, player.duration > 0 else { return }
    player.seek(seconds / player.duration)
  }

  // MARK: - 播放模式（PlayerStore.PlayMode ⇄ 系统 repeat/shuffle）

  private static func repeatMode(_ mode: PlayerStore.PlayMode) -> MediaCommand.RepeatMode {
    switch mode {
    case .single: return .one
    case .loopAll: return .all
    case .sequence, .shuffle: return .off
    }
  }

  /// 单枚举四态：请求的循环模式决定 repeat 维，shuffle 维保持原样
  private func setRepeatMode(_ mode: MediaCommand.RepeatMode) {
    guard let player else { return }
    switch mode {
    case .one:
      player.mode = .single
    case .all:
      player.mode = .loopAll
    case .off:
      if player.mode == .single || player.mode == .loopAll { player.mode = .sequence }
    @unknown default:
      return
    }
  }

  /// 请求的 shuffle 模式决定 shuffle 维，repeat 维（单曲/循环）保持原样
  private func setShuffleMode(_ mode: MediaCommand.ShuffleMode) {
    guard let player else { return }
    switch mode {
    case .items:
      player.mode = .shuffle
    case .off:
      if player.mode == .shuffle { player.mode = .sequence }
    case .collections:
      return // 歌单级随机：iMusic 无此粒度，忽略
    @unknown default:
      return
    }
  }
}
