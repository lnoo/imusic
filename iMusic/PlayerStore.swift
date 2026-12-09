import Foundation
import AVFoundation
import SwiftUI
import Observation
import CoreAudio

// MARK: - PlayerStore
// 对标 src/renderer/core/music/online.ts#getMusicUrl + utils.ts#handleGetOnlineMusicUrl
// 链路：getPlayQuality(按 qualityList ∩ song.types 降级) -> userApiEngine.callScript(musicUrl)
//       -> AVPlayer 播放；歌词/封面同理经 callScript(lyric/pic)，失败则直连官站兜底（MVP仅歌词透传失败即空）

@Observable @MainActor
final class PlayerStore {
  var current: MusicInfo?
  var queue: [MusicInfo] = []
  private(set) var queueContext: String?
  var isPlaying = false
  var resolvedUrl: String?
  var lyric: LyricInfo?
  var status = "就绪"
  var progress: Double = 0 // 0...1
  var currentTime: Double = 0 // 秒（歌词滚动用）
  var duration: Double = 0 // 总秒数
  var mode: PlayMode = .sequence // 播放模式（对标 store/player）
  var volume: Double = 1.0 // 0...1
  /// 歌词页显示中文翻译（仅非中文歌词且源提供 tlyric 时生效；any-listen player.isShowLyricTranslation 同位）
  var showTranslation: Bool = UserDefaults.standard.object(forKey: "lyric.showTranslation") as? Bool ?? true {
    didSet { UserDefaults.standard.set(showTranslation, forKey: "lyric.showTranslation") }
  }

  enum PlaybackState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
  }

  private(set) var playbackState: PlaybackState = .idle

  enum PlayMode: String, CaseIterable {
    case sequence = "顺序", loopAll = "循环", single = "单曲", shuffle = "随机"
  }

  var canTogglePlayback: Bool {
    // .idle + current 非 nil 为 stage 预装态（已装载未解析），同样可播（首次播走解析）
    current != nil && (playbackState == .ready || isFailed || playbackState == .idle)
  }
  
  private var isFailed: Bool {
    if case .failed = playbackState { return true }
    return false
  }

  var canSeek: Bool {
    playbackState == .ready && duration.isFinite && duration > 0
  }

  var canGoNext: Bool {
    guard let current, !queue.isEmpty else { return false }
    switch mode {
    case .loopAll:
      return true
    case .shuffle:
      return queue.contains { $0.id != current.id }
    case .sequence, .single:
      guard let index = queueIndex(of: current) else { return false }
      return index + 1 < queue.count
    }
  }

  var canGoPrevious: Bool {
    guard let current else { return false }
    switch mode {
    case .loopAll:
      return queue.count > 1 || playbackState == .ready
    case .shuffle:
      return queue.contains { $0.id != current.id } || playbackState == .ready
    case .sequence, .single:
      guard let index = queueIndex(of: current) else { return playbackState == .ready }
      return index > 0 || playbackState == .ready
    }
  }

  var modeIcon: String {
    switch mode {
    case .sequence: return "list.bullet"
    case .loopAll: return "repeat"
    case .single: return "repeat.1"
    case .shuffle: return "shuffle"
    }
  }

  func cycleMode() {
    let all = PlayMode.allCases
    mode = all[(all.firstIndex(of: mode)! + 1) % all.count]
  }

  /// 仅解析 URL（下载/分享用，不切播放）
  func resolveUrlOnly(_ song: MusicInfo) async -> String? {
    guard let engine, engine.inited,
          engine.sources[song.source.rawValue]?.actions.contains(.musicUrl) == true else { return nil }
    let q = pickQuality(for: song, supported: engine.qualitys[song.source.rawValue])
    if let u = try? await resolveFromScripts(song, quality: q) { return u }
    if let alt = await findOtherSource(song, quality: q) { return alt.url }
    return nil
  }

  /// 统一走引擎的多脚本调度：按优先级选源 + 音质降级 + 失败脚本排除重试
  /// （对齐 isolate/index.ts getMusicUrl；调用方仍保留换源/内置兜底）。
  private func resolveFromScripts(_ song: MusicInfo, quality: MusicQuality) async throws -> String? {
    guard let engine, engine.inited else { return nil }
    let value = try await engine.callScript(source: song.source.rawValue, action: .musicUrl,
                                            quality: quality, music: song)
    return value as? String
  }

  private var player = AVPlayer()
  @ObservationIgnored private var timeObserver: Any?
  @ObservationIgnored private var playerStatusObservation: NSKeyValueObservation?
  @ObservationIgnored private var playerTimeControlObservation: NSKeyValueObservation?
  @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
  @ObservationIgnored private var itemDurationObservation: NSKeyValueObservation?
  @ObservationIgnored private var playerFailed = false
  private var engine: UserApiEngine?
  var searcher: SearchService? // 换源用（AppState 注入）
  /// 内置模式音质表（AppState 同步：自定义源生效时为 engine.qualitys，否则注册表内置表）
  /// 对标桌面端 store qualityList + getPlayQuality 的 list?.includes(q)
  var qualityMap: [String: [MusicQuality]] = [:]
  /// 播放代次：连点上/下首时只认最后一次 resolve，防止旧任务后到覆盖
  private var playToken = 0
  /// 因输出路由变化被自动暂停时，记录暂停前的输出设备 UID。
  /// 默认输出切回该设备（如重新戴上耳机）且期间无任何手动播放/暂停操作时，自动续播一次。
  /// 必须用 UID 而非 AudioDeviceID 匹配：蓝牙设备彻底断连（AirPods 入盒）后重连会被分配新 ID，UID 不变。
  @ObservationIgnored private var pausedByRouteChangeDeviceUID: String?

  init() {
    configurePlayer()
    OutputRouteMonitor.shared.start { [weak self] in self?.outputRouteChanged() }
    NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] notification in
      guard let item = notification.object as? AVPlayerItem else { return }
      let itemID = ObjectIdentifier(item)
      Task { @MainActor [weak self] in
        guard let self,
              let currentItem = self.player.currentItem,
              ObjectIdentifier(currentItem) == itemID else { return }
        self.ended()
      }
    }
    NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] notification in
      guard let item = notification.object as? AVPlayerItem else { return }
      let itemID = ObjectIdentifier(item)
      let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
      Task { @MainActor [weak self] in
        guard let self,
              let currentItem = self.player.currentItem,
              ObjectIdentifier(currentItem) == itemID else { return }
        self.setPlaybackFailure(message.map { "播放失败：\($0)" } ?? "播放失败")
      }
    }
  }

  private func configurePlayer() {
    let playerID = ObjectIdentifier(player)
    playerStatusObservation = player.observe(\.status, options: [.initial, .new]) { [weak self] player, _ in
      let rawStatus = player.status.rawValue
      Task { @MainActor [weak self] in
        self?.handlePlayerStatus(rawStatus, playerID: playerID)
      }
    }
    playerTimeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
      let rawStatus = player.timeControlStatus.rawValue
      Task { @MainActor [weak self] in
        self?.handlePlayerTimeControlStatus(rawStatus, playerID: playerID)
      }
    }
    let observedPlayer = player
    timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
      let itemID = observedPlayer.currentItem.map(ObjectIdentifier.init)
      Task { @MainActor [weak self] in
        self?.syncPlaybackState(time: time, from: observedPlayer, itemID: itemID)
      }
    }
  }

  private func replacePlayer() {
    if let timeObserver {
      player.removeTimeObserver(timeObserver)
    }
    playerStatusObservation?.invalidate()
    playerTimeControlObservation?.invalidate()
    itemStatusObservation?.invalidate()
    itemDurationObservation?.invalidate()
    timeObserver = nil
    playerStatusObservation = nil
    playerTimeControlObservation = nil
    itemStatusObservation = nil
    itemDurationObservation = nil
    let replacement = AVPlayer()
    replacement.volume = player.volume
    player = replacement
    playerFailed = false
    configurePlayer()
  }

  /// 队列定位按 id，不用全字段相等（picUrl/extra 回填后 current ≠ queue 元素）
  private func queueIndex(of song: MusicInfo?) -> Int? {
    guard let song else { return nil }
    return queue.firstIndex { $0.id == song.id }
  }

  private func shuffledSong(avoiding songID: String?) -> MusicInfo? {
    if let songID {
      let candidates = queue.filter { $0.id != songID }
      if let song = candidates.randomElement() { return song }
    }
    return queue.randomElement()
  }

  private func installCurrentItem(_ item: AVPlayerItem?) {
    itemStatusObservation?.invalidate()
    itemDurationObservation?.invalidate()
    itemStatusObservation = nil
    itemDurationObservation = nil
    player.replaceCurrentItem(with: item)
    guard let item else { return }
    let itemID = ObjectIdentifier(item)
    itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      let rawStatus = item.status.rawValue
      let message = item.error?.localizedDescription
      Task { @MainActor [weak self] in
        self?.handleItemStatus(rawStatus, message: message, itemID: itemID)
      }
    }
    itemDurationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self] item, _ in
      let seconds = item.duration.seconds
      Task { @MainActor [weak self] in
        self?.handleItemDuration(seconds, itemID: itemID)
      }
    }
  }

  private func handlePlayerStatus(_ rawStatus: Int, playerID: ObjectIdentifier) {
    guard ObjectIdentifier(player) == playerID,
          let status = AVPlayer.Status(rawValue: rawStatus) else { return }
    if status == .failed {
      playerFailed = true
      itemStatusObservation?.invalidate()
      itemDurationObservation?.invalidate()
      itemStatusObservation = nil
      itemDurationObservation = nil
      setPlaybackFailure("播放器启动失败")
    } else {
      playerFailed = false
    }
  }

  private func handlePlayerTimeControlStatus(_ rawStatus: Int, playerID: ObjectIdentifier) {
    guard ObjectIdentifier(player) == playerID,
          !playerFailed,
          let status = AVPlayer.TimeControlStatus(rawValue: rawStatus),
          playbackState == .ready else { return }
    isPlaying = status != .paused
  }

  private func handleItemStatus(_ rawStatus: Int, message: String?, itemID: ObjectIdentifier) {
    guard !playerFailed,
          let item = player.currentItem, ObjectIdentifier(item) == itemID,
          let itemStatus = AVPlayerItem.Status(rawValue: rawStatus) else { return }
    switch itemStatus {
    case .readyToPlay:
      let wasReady = playbackState == .ready
      playbackState = .ready
      if !wasReady {
        status = isPlaying ? "正在播放 \(current?.name ?? "")" : "已暂停"
      }
      updatePlaybackTime(player.currentTime(), duration: item.duration.seconds)
    case .failed:
      setPlaybackFailure(message.map { "播放失败：\($0)" } ?? "播放失败")
    case .unknown:
      isPlaying = false
    @unknown default:
      isPlaying = false
    }
  }

  private func handleItemDuration(_ seconds: Double, itemID: ObjectIdentifier) {
    guard !playerFailed,
          let item = player.currentItem,
          ObjectIdentifier(item) == itemID else { return }
    updatePlaybackTime(player.currentTime(), duration: seconds)
  }

  private func syncPlaybackState(time: CMTime, from p: AVPlayer, itemID: ObjectIdentifier?) {
    guard !playerFailed, p === player, let item = p.currentItem else { return }
    if let itemID, ObjectIdentifier(item) != itemID { return }
    guard item.status == .readyToPlay else {
      if item.status == .failed {
        setPlaybackFailure(item.error.map { "播放失败：\($0.localizedDescription)" } ?? "播放失败")
      }
      return
    }
    let wasReady = playbackState == .ready
    playbackState = .ready
    isPlaying = p.timeControlStatus != .paused
    if !wasReady {
      status = isPlaying ? "正在播放 \(current?.name ?? "")" : "已暂停"
    }
    updatePlaybackTime(time, duration: item.duration.seconds)
  }

  private func updatePlaybackTime(_ time: CMTime, duration itemDuration: Double) {
    guard itemDuration.isFinite, itemDuration > 0 else {
      progress = 0
      currentTime = 0
      duration = 0
      return
    }
    duration = itemDuration
    guard time.seconds.isFinite else { return }
    currentTime = max(0, min(time.seconds, itemDuration))
    progress = duration > 0 ? currentTime / duration : 0
  }

  private func resetPlaybackPosition() {
    progress = 0
    currentTime = 0
    duration = 0
  }

  private func setPlaybackFailure(_ message: String) {
    playbackState = .failed(message)
    isPlaying = false
    resolvedUrl = nil
    pausedByRouteChangeDeviceUID = nil
    status = message
  }

  /// 播完按模式切歌（对标 core/music 队列逻辑）
  private func ended() {
    switch mode {
    case .single:
      player.seek(to: .zero)
      player.playImmediately(atRate: 1)
      isPlaying = true
      status = "正在播放 \(current?.name ?? "")"
    case .shuffle:
      guard !queue.isEmpty else {
        isPlaying = false
        status = "播放结束"
        return
      }
      guard let song = shuffledSong(avoiding: current?.id) else { return }
      play(song)
    case .sequence:
      if let index = queueIndex(of: current), index + 1 < queue.count {
        play(queue[index + 1])
      } else {
        isPlaying = false
        status = "播放结束"
      }
    case .loopAll:
      guard !queue.isEmpty else {
        isPlaying = false
        status = "播放结束"
        return
      }
      if let index = queueIndex(of: current) {
        play(queue[(index + 1) % queue.count])
      } else {
        play(queue[0])
      }
    }
  }

  func attach(engine: UserApiEngine) { self.engine = engine }

  /// 取当前歌曲可用且源支持的最高音质（high->low 找交集，任何操作均用最高档）
  func pickQuality(for song: MusicInfo, supported: [MusicQuality]?) -> MusicQuality {
    let avail = Set(song.availableQualitys)
    let sup = supported.map(Set.init)
      ?? qualityMap[song.source.rawValue].map(Set.init)
      ?? Set(MusicQuality.highToLow)
    let pref = MusicQuality.highToLow
    for q in pref where avail.contains(q) && sup.contains(q) { return q }
    // 源支持表与歌曲可用无交集时（如内置兜底），退回歌曲自身最高档，保证有声
    for q in pref where avail.contains(q) { return q }
    return .q128k
  }

  func play(_ song: MusicInfo, in list: [MusicInfo]? = nil, context: String? = nil) {
    if let list {
      queue = list
      queueContext = context
    }
    playToken &+= 1
    let token = playToken
    pausedByRouteChangeDeviceUID = nil // 手动切歌后不再自动续播
    if playerFailed || player.status == .failed { replacePlayer() }
    player.pause()
    installCurrentItem(nil)
    current = song
    playbackState = .loading
    isPlaying = false
    resolvedUrl = nil
    lyric = nil
    resetPlaybackPosition()
    LibraryStore.shared.pushHistory(song)
    Task { await resolveAndPlay(song, token: token) }
  }

  /// 预装队列到待播状态（不解析直链、不播放、不写历史）：current 指向首曲、进度归零，
  /// playbackState=.idle 表示「已装载未解析」；首次 toggle/togglePlay 走 play(current) 解析链路。
  func stage(_ song: MusicInfo, in list: [MusicInfo], context: String?) {
    queue = list
    queueContext = context
    playToken &+= 1 // 作废在途解析
    pausedByRouteChangeDeviceUID = nil
    player.pause()
    installCurrentItem(nil)
    current = song
    playbackState = .idle
    isPlaying = false
    resolvedUrl = nil
    lyric = nil
    resetPlaybackPosition()
    status = "就绪"
  }

  /// 默认输出设备断连/切走 → 暂停；之后默认输出切回暂停前设备（如重新戴上耳机）→ 自动续播。
  /// 设备用 UID 而非 AudioDeviceID 匹配：AirPods 放回盒子彻底断连后重连，CoreAudio 会重新注册
  /// 一个新的 AudioDeviceID，只有 UID（蓝牙按 MAC 派生）跨重连保持稳定。
  /// 仅续播"因路由变化产生的暂停"：期间用户手动播放/暂停/切歌过则不再自动续播。
  private func outputRouteChanged() {
    let previousID = OutputRouteMonitor.previousDeviceID
    let newUID = OutputRouteMonitor.shared.activeDeviceUID
    // 离开的设备：优先用变化前留存的 UID（断连场景旧 ID 已被销毁、按 ID 查不到 UID）
    let previousUID = OutputRouteMonitor.previousDeviceUID ?? OutputRouteMonitor.uid(for: previousID)
    if let pausedUID = pausedByRouteChangeDeviceUID, let newUID, newUID == pausedUID {
      pausedByRouteChangeDeviceUID = nil
      guard !isPlaying, playbackState == .ready, current != nil else { return }
      rewindIfNeeded()
      player.playImmediately(atRate: 1)
      isPlaying = true
      status = "输出设备已恢复，继续播放"
      return
    }
    // 同一物理设备重新注册（ID 变了、UID 未变）：不算路由变化，不打断播放
    if let newUID, newUID == previousUID { return }
    guard isPlaying else { return }
    pausedByRouteChangeDeviceUID = previousUID
    let deviceRemoved = !OutputRouteMonitor.deviceStillConnected(previousID)
    player.pause()
    isPlaying = false
    status = deviceRemoved ? "输出设备已断开，已暂停（重新连接后自动续播）" : "输出设备已切换，已暂停（切回后自动续播）"
  }

  func togglePlay(_ on: Bool) {
    pausedByRouteChangeDeviceUID = nil // 手动操作后不再自动续播
    if on {
      guard canTogglePlayback else { return }
      if case .failed = playbackState, let current {
        play(current)
      } else if playbackState == .idle, let current {
        play(current) // 预装未解析：首次播放走解析链路
      } else if !isPlaying {
        rewindIfNeeded()
        player.playImmediately(atRate: 1)
        isPlaying = true
        status = "正在播放 \(current?.name ?? "")"
      }
    } else if isPlaying {
      player.pause()
      isPlaying = false
      status = "已暂停"
    }
  }

  func toggle() {
    pausedByRouteChangeDeviceUID = nil // 手动操作后不再自动续播
    if isPlaying {
      player.pause()
      isPlaying = false
      status = "已暂停"
      return
    }
    guard canTogglePlayback else { return }
    if case .failed = playbackState, let current {
      play(current)
      return
    }
    if playbackState == .idle, let current {
      play(current) // 预装未解析：首次播放走解析链路
      return
    }
    rewindIfNeeded()
    player.playImmediately(atRate: 1)
    isPlaying = true
    status = "正在播放 \(current?.name ?? "")"
  }

  func next() {
    guard let current, canGoNext else { return }
    if mode == .shuffle, let song = shuffledSong(avoiding: current.id) {
      play(song)
      return
    }
    if mode == .loopAll, !queue.isEmpty {
      if let index = queueIndex(of: current) {
        play(queue[(index + 1) % queue.count])
      } else {
        play(queue[0])
      }
      return
    }
    guard let index = queueIndex(of: current), index + 1 < queue.count else { return }
    play(queue[index + 1])
  }

  func prev() {
    guard let current, canGoPrevious else { return }
    if mode == .shuffle, let song = shuffledSong(avoiding: current.id) {
      play(song)
      return
    }
    if mode == .loopAll,
       let index = queueIndex(of: current),
       !queue.isEmpty {
      play(queue[(index - 1 + queue.count) % queue.count])
      return
    }
    if let index = queueIndex(of: current), index > 0 {
      play(queue[index - 1])
      return
    }
    guard playbackState == .ready else { return }
    pausedByRouteChangeDeviceUID = nil // 手动重播后不再自动续播
    player.seek(to: .zero)
    player.playImmediately(atRate: 1)
    progress = 0
    currentTime = 0
    isPlaying = true
    status = "正在播放 \(current.name)"
  }

  private func rewindIfNeeded() {
    guard duration.isFinite, duration > 0, currentTime >= duration - 0.05 else { return }
    seek(0)
  }

  func seek(_ ratio: Double) {
    guard ratio.isFinite,
          canSeek,
          let item = player.currentItem,
          item.duration.seconds.isFinite,
          item.duration.seconds > 0 else { return }
    let clampedRatio = max(0, min(1, ratio))
    let target = CMTime(seconds: item.duration.seconds * clampedRatio, preferredTimescale: 600)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    currentTime = target.seconds
    progress = clampedRatio
  }

  func setVolume(_ value: Double) {
    volume = max(0, min(1, value))
    player.volume = Float(volume)
  }

  // MARK: resolve
  private func resolveAndPlay(_ song: MusicInfo, token: Int) async {
    guard token == playToken else { return }
    status = "正在获取播放链接…"
    resolvedUrl = nil; lyric = nil
    do {
      let sup = engine?.inited == true ? engine?.qualitys[song.source.rawValue] : nil
      let q = pickQuality(for: song, supported: sup)
      var urlStr: String?
      var played: MusicInfo = song
      // 1) 自定义源优先：统一交给引擎多脚本调度（音质降级 + 失败脚本 exclude 递归），
      //    不再只对单个 JSContext 试一次。
      if let engine, engine.inited,
         engine.sources[song.source.rawValue]?.actions.contains(.musicUrl) == true {
        do {
          urlStr = try await resolveFromScripts(song, quality: q)
          guard token == playToken else { return }
          if urlStr != nil { status = "自定义源解析中" }
        } catch {
          guard token == playToken else { return }
          // 2) 换源播放（对标 core/music findMusic）：引擎全部候选失败后的次级兜底
          status = "本源失败，正在换源…"
          if let alternative = await findOtherSource(song, quality: q) {
            guard token == playToken else { return }
            played = alternative.song
            urlStr = alternative.url
            status = "已换源 \(alternative.song.source.rawValue)"
          }
        }
      }
      // 2) MVP兜底：注册表 fallbackUrl（对标 any-listen musicUrl；kw www playUrl 签名直链 /
      //    wy·tx 走 GD音乐台同源接口；无自定义源或脚本失败时兜底可播）
      /// GD音乐台扩展 updatePlayingMusicQuality：把实际解析出的档位回写播放项
      var gdActualQuality: MusicQuality?
      if urlStr == nil, song.source != .local {
        if let info = await SourceRegistry.capability(id: song.source.rawValue)?.fallbackUrl?(song, q) {
          urlStr = info.url
          status = "内置兜底解析中"
          if ALGdResourceIds.toGdSource(song.source.rawValue) != nil {
            gdActualQuality = info.quality
          }
        }
      }
      guard token == playToken else { return }
      guard let s = urlStr, let url = URL(string: s) else { throw NSError(domain: "LX", code: -1, userInfo: [NSLocalizedDescriptionKey: "无可用播放链接"]) }
      resolvedUrl = s
      if let actual = gdActualQuality {
        played.qualitys = ALQualityBridge.qualitys(fromBr: ALQualityBridge.toBr(actual))
      }
      if played.id != song.id || gdActualQuality != nil {
        current = played
        if let i = queue.firstIndex(where: { $0.id == song.id }) { queue[i] = played }
      }
      let item = AVPlayerItem(url: url)
      installCurrentItem(item)
      // 随心听律动：旁路二次解码接上真实流地址（失败自动落模拟律动，不影响播放）
      player.playImmediately(atRate: 1)
      isPlaying = true
      status = "正在准备 \(played.name)"
      // 3) 歌词/封面：若源声明 lyric/pic 则走沙箱，否则留空
      Task {
        do { try await self.fetchLyricPic(played, token: token) } catch { }
      }
    } catch {
      guard token == playToken else { return }
      setPlaybackFailure("播放失败：\(error.localizedDescription)")
    }
  }

  /// 换源：在其他源找同曲并取 URL（engine 需声明对应 source+musicUrl；候选源来自注册表）
  private func findOtherSource(_ song: MusicInfo, quality: MusicQuality) async -> (song: MusicInfo, url: String)? {
    guard let engine, let searcher else { return nil }
    for cap in SourceRegistry.searchable.filter({ $0.id != song.source.rawValue && $0.id != "local" }) {
      guard let src = MusicSource(rawValue: cap.id),
            engine.sources[src.rawValue]?.actions.contains(.musicUrl) == true,
            let alt = await searcher.findSimilar(song, in: src),
            let v = try? await engine.callScript(source: src.rawValue, action: .musicUrl,
                                                 quality: pickQuality(for: alt, supported: engine.qualitys[src.rawValue]),
                                                 music: alt),
            let u = v as? String else { continue }
      return (alt, u)
    }
    return nil
  }

  private func isCurrentRequest(for song: MusicInfo, token: Int) -> Bool {
    token == playToken && current?.id == song.id
  }

  private func fetchLyricPic(_ song: MusicInfo, token: Int) async throws {
    var gotLyric = false
    var gotPic = false
    if let engine, engine.inited {
      if engine.sources[song.source.rawValue]?.actions.contains(.lyric) == true {
        let value = try? await engine.callScript(source: song.source.rawValue, action: .lyric, quality: .q128k, music: song)
        guard isCurrentRequest(for: song, token: token) else { return }
        if let info = value as? LyricInfo {
          lyric = info
          gotLyric = true
        }
      }
      if engine.sources[song.source.rawValue]?.actions.contains(.pic) == true {
        let value = try? await engine.callScript(source: song.source.rawValue, action: .pic, quality: .q128k, music: song)
        guard isCurrentRequest(for: song, token: token) else { return }
        if let url = value as? String, var updated = current {
          updated.picUrl = url
          current = updated
          gotPic = true
        }
      }
    }
    // 官站兜底（对标各源 lyric.js/pic.js；tx QRC 与 mg mrc 跳过，只走自定义源）
    if !gotLyric {
      let value = try await OfficialLyric.fetch(song)
      guard isCurrentRequest(for: song, token: token) else { return }
      if let info = value {
        lyric = info
        gotLyric = true
      }
    }
    if !gotPic {
      let value = await OfficialPic.fetch(song)
      guard isCurrentRequest(for: song, token: token) else { return }
      if let url = value, var updated = current {
        updated.picUrl = url
        current = updated
        gotPic = true
      }
    }
    // 跨源兜底（对标 handleGetOnlineLyricInfo/handleGetOnlinePicUrl 的 getOtherSource 链）：
    // 主源无歌词/封面时，用同曲他源结果重试
    if (!gotLyric || !gotPic), let searcher {
      let candidates = await searcher.findSimilarCandidates(song)
      guard isCurrentRequest(for: song, token: token) else { return }
      for alternative in candidates.prefix(3) {
        if !gotLyric {
          let value = try? await OfficialLyric.fetch(alternative)
          guard isCurrentRequest(for: song, token: token) else { return }
          if let info = value {
            lyric = info
            gotLyric = true
          }
        }
        if !gotPic {
          let value = await OfficialPic.fetch(alternative)
          guard isCurrentRequest(for: song, token: token) else { return }
          if let url = value, var updated = current {
            updated.picUrl = url
            current = updated
            gotPic = true
          }
        }
        if gotLyric && gotPic { break }
      }
    }
  }
}

// MARK: - OutputRouteMonitor
// 默认输出设备监听：设备断连或系统把默认输出切走（AirPods 摆下入盒、拔线、手动切源）时回调。
// macOS 无公开的"摘下耳机"事件（iOS 的 AVAudioSession route 通知不可用），
// 因此能覆盖的是设备断连/默认输出变化；摘下耳机但未断连（放桌上）收不到事件，属已知限制。
// 策略：断连/切走 → 暂停；之后默认输出切回暂停前的设备（如重新戴上耳机）→ 自动续播。
// 设备身份用 UID（kAudioDevicePropertyDeviceUID）匹配：AudioDeviceID 不跨连接稳定，
// AirPods 入盒彻底断连后重连会被 CoreAudio 重新注册为新 ID，蓝牙 UID（按 MAC 派生）则不变。
@MainActor
final class OutputRouteMonitor {
  static let shared = OutputRouteMonitor()
  /// 上一次的默认输出设备 ID（变化回调里取，用于区分"断开"与"切到另一设备"）
  private(set) static var previousDeviceID = AudioDeviceID(kAudioObjectUnknown)
  /// 上一次的默认输出设备 UID（设备还存活时缓存，断连销毁后仍可按 UID 认出重连的同一副耳机）
  private(set) static var previousDeviceUID: String?

  private var listenerBlock: AudioObjectPropertyListenerBlock?
  /// 当前默认输出设备 ID（变化回调里取，用于判断是否切回了暂停前的设备）
  private(set) var activeDeviceID = AudioDeviceID(kAudioObjectUnknown)
  /// 当前默认输出设备 UID（同上，在设备存活期间缓存）
  private(set) var activeDeviceUID: String?
  private var onChange: (() -> Void)?

  /// 设备稳定标识：kAudioDevicePropertyDeviceUID。蓝牙设备按 MAC 地址派生，断连重连/重新注册不变。
  static func uid(for id: AudioDeviceID) -> String? {
    guard id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyDeviceUID,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var uidRef: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &uidRef)
    guard status == noErr, let uid = uidRef?.takeRetainedValue() else { return nil }
    let str = uid as String
    return str.isEmpty ? nil : str
  }

  private static var defaultOutputDeviceID: AudioDeviceID {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var deviceID = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
    return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
  }

  /// 该设备是否仍存在于当前设备列表（用于区分断开 vs 切换）
  static func deviceStillConnected(_ id: AudioDeviceID) -> Bool {
    guard id != AudioDeviceID(kAudioObjectUnknown) else { return false }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
          size >= UInt32(MemoryLayout<AudioDeviceID>.size) else { return false }
    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    let buffer = UnsafeMutablePointer<AudioDeviceID>.allocate(capacity: count)
    defer { buffer.deallocate() }
    var readSize = size
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &readSize, buffer) == noErr else { return false }
    return (0..<count).contains { buffer[$0] == id }
  }

  /// 开始监听（幂等）；仅在默认输出设备 ID 真正变化时回调，于主队列执行
  func start(_ onChange: @escaping () -> Void) {
    guard listenerBlock == nil else { return }
    self.onChange = onChange
    activeDeviceID = Self.defaultOutputDeviceID
    activeDeviceUID = Self.uid(for: activeDeviceID)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      Task { @MainActor [weak self] in self?.routeChanged() }
    }
    listenerBlock = block
    AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
  }

  private func routeChanged() {
    let newID = Self.defaultOutputDeviceID
    guard newID != activeDeviceID else { return }
    Self.previousDeviceID = activeDeviceID
    // 先留存旧设备 UID（此刻可能已被销毁，取不到时靠上次存活期间的缓存）
    Self.previousDeviceUID = activeDeviceUID
    activeDeviceID = newID
    activeDeviceUID = Self.uid(for: newID)
    onChange?()
  }
}
