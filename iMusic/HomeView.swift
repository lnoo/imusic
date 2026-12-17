import SwiftUI
import UniformTypeIdentifiers

// MARK: - 主页（发现页）
struct HomeView: View {
  @Environment(AppState.self) private var app
  @Environment(SearchService.self) private var search
  @Environment(LibraryStore.self) private var library
  @Binding var sel: SideItem

  @State private var sourceTab: String = {
    let saved = UserDefaults.standard.string(forKey: "home.sourceId") ?? ""
    return HomeBoards.sources.contains(where: { $0.id == saved }) ? saved : HomeBoards.defaultSourceId
  }()
  @State private var boardTab: String = {
    let saved = UserDefaults.standard.string(forKey: "home.boardId") ?? ""
    if HomeBoards.board(id: saved) != nil { return saved }
    // 动态目录的榜（source__key）：源合法即接受，目录加载后 normalize 兜底
    let parts = saved.split(separator: "__")
    if parts.count == 2, HomeBoards.sources.contains(where: { $0.id == parts[0] }) { return saved }
    return HomeBoards.defaultBoardId
  }()
  @State private var sourceMenuHovered = false
  /// 拖拽排序中的卡片（onDrag 起点；落点换位由 BoardDropDelegate 处理）
  @State private var draggingBoard: HomeBoard?

  // MARK: - 派生数据

  private var favSongs: [MusicInfo] {
    library.playlists.first(where: { $0.id == "fav" })?.songs ?? []
  }

  private var boards: [HomeBoard] {
    search.boards(for: sourceTab)
  }

  private var chartSongs: [MusicInfo] {
    search.homeCharts[boardTab] ?? []
  }

  private func boardCount(_ b: HomeBoard) -> Int {
    search.homeCharts[b.id]?.count ?? 0
  }

  private var heroPick: MusicInfo? {
    chartSongs.first ?? search.hot.first ?? library.history.first ?? favSongs.first
  }

  /// 榜单数据年龄（"刚刚更新 / X分钟前 / X小时前"），缓存场景下告知用户数据新鲜度
  private var chartsAgeText: String? {
    chartAgeText(from: search.homeChartsUpdatedAt)
  }

  private var dateText: String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 EEEE"
    return f.string(from: Date())
  }

  // MARK: - 动作

  /// boardTab 归位：保证指向当前源内有数据的榜（优先保持用户选择）
  private func normalizeBoardTab() {
    if board.sourceId != sourceTab || boardCount(board) == 0 {
      if let hasData = boards.first(where: { boardCount($0) > 0 }) {
        boardTab = hasData.id
      } else if board.sourceId != sourceTab, let first = boards.first {
        boardTab = first.id
      }
    }
  }

  private var board: HomeBoard {
    search.board(id: boardTab) ?? HomeBoards.board(id: HomeBoards.defaultBoardId)!
  }

  // MARK: - 视图

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 24) {
        randomListen
          .frame(maxWidth: .infinity, alignment: .leading)
        boardCards
      }
      .padding(Theme.spaceLG)
      .glassScrollEdges()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
    .task {
      search.loadBoardOrders()
      if search.hot.isEmpty { await search.loadHot() }
      await search.loadBoardCatalog(for: sourceTab)
      if !search.hasCharts(for: sourceTab) {
        // 缓存秒开：有效期内展示缓存 + 后台静默刷新；过期/无缓存则前台等待网络
        let fresh = search.restoreHomeChartsCache()
        normalizeBoardTab()
        if fresh {
          Task { await search.loadHomeCharts(for: sourceTab) }
        } else {
          await search.loadHomeCharts(for: sourceTab)
        }
        normalizeBoardTab()
      } else {
        normalizeBoardTab()
      }
    }
    .onChange(of: sourceTab) { _, new in
      UserDefaults.standard.set(new, forKey: "home.sourceId")
      normalizeBoardTab()
      UserDefaults.standard.set(boardTab, forKey: "home.boardId")
      Task {
        await search.loadBoardCatalog(for: new)
        normalizeBoardTab()
        if !search.hasCharts(for: new) {
          await search.loadHomeCharts(for: new)
        }
      }
    }
    .onChange(of: boardTab) { _, new in
      UserDefaults.standard.set(new, forKey: "home.boardId")
    }
  }

  // MARK: 来源切换（低感知幽灵文字菜单，收进标题行尾部）
  private var sourceMenu: some View {
    Menu {
      ForEach(HomeBoards.sources, id: \.id) { cap in
        Button {
          sourceTab = cap.id
        } label: {
          HStack(spacing: 6) {
            Text(cap.displayName)
            if sourceTab == cap.id {
              Image(systemName: "checkmark")
            }
          }
        }
      }
    } label: {
      HStack(spacing: 3) {
        Text(HomeBoards.sources.first(where: { $0.id == sourceTab })?.displayName ?? "选择来源")
          .font(Theme.caption())
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .medium))
      }
      .foregroundStyle(sourceMenuHovered ? Theme.text : Theme.text2)
      .contentShape(Rectangle())
      .onHover { sourceMenuHovered = $0 }
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("切换榜单来源")
  }

  // MARK: 榜单卡片（对标官方榜卡片：封面 + Top3 预览 + 更新时间，点击进入榜单详情页）

  private var boardCards: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("热门榜单")
          .font(Theme.title())
          .tracking(Theme.tracking(for: 16))
          .foregroundStyle(Theme.text)
          .help("拖拽榜单卡片可自定义排序，喜欢的榜排前面")
        sourceMenu
          .padding(.top, 4)
        Spacer()
        if let age = chartsAgeText {
          Text(age)
            .font(Theme.caption())
            .foregroundStyle(Theme.text2)
        }
        if search.hasCustomBoardOrder(for: sourceTab) {
          Button {
            search.resetBoardOrder(for: sourceTab)
          } label: {
            Image(systemName: "arrow.uturn.backward")
              .foregroundStyle(Theme.text2)
          }
          .buttonStyle(.borderless)
          .disabled(search.homeChartsLoading)
          .help("恢复默认榜单排序")
        }
        Button {
          Task { await search.loadHomeCharts(for: sourceTab) }
        } label: {
          Image(systemName: "arrow.clockwise")
            .foregroundStyle(Theme.text2)
        }
        .buttonStyle(.borderless)
        .disabled(search.homeChartsLoading)
        .help("刷新榜单")
      }

      if search.homeChartsLoading && search.loadingSourceId == sourceTab && boards.allSatisfy({ boardCount($0) == 0 }) {
        HStack {
          Spacer()
          ProgressView()
            .padding(.vertical, 28)
          Spacer()
        }
      } else {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 12)],
          spacing: 12
        ) {
          ForEach(boards) { b in
            HomeBoardCard(board: b, songs: search.homeCharts[b.id] ?? [], errorText: search.homeChartsErrors[b.id], ageText: chartsAgeText) {
              boardTab = b.id
              sel = .board(b.id)
            }
            .onDrag {
              draggingBoard = b
              return NSItemProvider(object: b.id as NSString)
            }
            .onDrop(of: [.text], delegate: BoardDropDelegate(
              target: b,
              dragging: $draggingBoard,
              onMove: { drag, target in search.moveBoard(source: sourceTab, drag: drag, onto: target) }
            ))
          }
        }
        .padding(.vertical, 2)
      }

      if let e = search.homeChartsError, boards.allSatisfy({ boardCount($0) == 0 }) {
        Text(e)
          .font(.caption)
          .foregroundStyle(Theme.text2)
      }
    }
  }

  // MARK: 随心听

  private var randomListen: some View {
    RandomListenModule()
  }
}

// MARK: - 榜单数据年龄（主页卡片与榜单详情共用）

fileprivate func chartAgeText(from t: Date?) -> String? {
  guard let t else { return nil }
  let mins = Int(Date().timeIntervalSince(t) / 60)
  if mins < 1 { return "刚刚更新" }
  if mins < 60 { return "\(mins)分钟前更新" }
  return "\(mins / 60)小时前更新"
}

// MARK: - 榜单详情页（主页榜单卡片点入；对标网易云榜单页：大标题 + 播放全部 + 分列歌曲表）

struct BoardDetailView: View {
  @Environment(SearchService.self) private var search
  @Environment(PlayerStore.self) private var player
  var boardId: String
  @Binding var sel: SideItem

  @State private var songs: [MusicInfo] = []
  @State private var loading = false
  @State private var didLoad = false
  @State private var errorText: String?
  @State private var updatedAt: Date?
  @State private var selectedSongID: String?

  private var board: HomeBoard? { search.board(id: boardId) }

  private var sourceName: String {
    guard let b = board else { return "" }
    return HomeBoards.sources.first(where: { $0.id == b.sourceId })?.displayName ?? b.sourceId
  }

  private var ageText: String? {
    chartAgeText(from: updatedAt ?? search.homeChartsUpdatedAt)
  }

  private var subtitleText: String {
    var parts = ["\(sourceName) · 共 \(songs.count) 首"]
    if let age = ageText { parts.append(age) }
    return parts.joined(separator: " · ")
  }

  private var displayTitle: String {
    board?.name ?? "歌单"
  }

  private var displayCategory: String {
    board?.category ?? ""
  }

  var body: some View {
    Group {
      if board != nil {
        List {
          Section {
            detailHeader
              .listRowInsets(EdgeInsets(top: 24, leading: 24, bottom: 7, trailing: 24))
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
            actionBar
              .listRowInsets(EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 24))
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
            columnHeader
              .listRowInsets(EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 24))
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
          }
          if songs.isEmpty {
            Section {
              listPlaceholder
                .listRowInsets(EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 24))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
          } else {
            Section {
              ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                SongRow(
                  song: song, queue: songs, showIndex: i + 1,
                  isSelected: selectedSongID == song.id,
                  onSelect: { selectedSongID = song.id }
                )
                  .listRowInsets(EdgeInsets(top: 3, leading: 24, bottom: 3, trailing: 24))
                  .listRowBackground(Color.clear)
                  .listRowSeparator(.hidden)
              }
              // 底部让位：macOS List 不支持 contentMargins（祖先/直加均无效），末尾透明垫高行兜底
              Color.clear
                .frame(height: PlayerBar.clearance)
                .accessibilityHidden(true)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
          }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
      } else {
        EmptyStateView(
          title: "榜单不存在",
          systemImage: "exclamationmark.triangle",
          description: ""
        )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
    .task { await load() }
  }

  // MARK: 大标题

  private var detailHeader: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          Text(displayTitle)
            .font(Theme.display())
            .tracking(Theme.tracking(for: 32))
            .foregroundStyle(Theme.text)
          if !displayCategory.isEmpty {
            Text(displayCategory)
              .font(Theme.caption(.semibold))
              .foregroundStyle(Theme.accentText)
          }
        }
        Text(subtitleText)
          .font(Theme.body())
          .foregroundStyle(Theme.text2)
      }
      Spacer()
    }
  }

  // MARK: 播放全部 / 随机 / 刷新

  private var actionBar: some View {
    HStack(spacing: 10) {
      Button {
        playAll()
      } label: {
        Label("播放全部", systemImage: "play.fill")
          .font(Theme.body(.semibold))
          .padding(.horizontal, 6)
      }
      .buttonStyle(.glassProminent)
      .tint(Theme.accentText)
      .foregroundStyle(Theme.textOnAccent)
      .disabled(songs.isEmpty)

      Button {
        playShuffle()
      } label: {
        Label("随机播放", systemImage: "shuffle")
      }
      .buttonStyle(.glass)
      .tint(Theme.text2)
      .disabled(songs.isEmpty)

      if loading && !songs.isEmpty {
        ProgressView()
          .controlSize(.small)
      }

      Spacer()

      Button {
        Task { await load(force: true) }
      } label: {
        Label(loading ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
      }
      .buttonStyle(.glass)
      .tint(Theme.text2)
      .controlSize(.small)
      .disabled(loading)
    }
  }

  // MARK: 列表头（# / 歌曲 / 专辑 / 喜欢 / 时长）

  private var columnHeader: some View {
    SongTableHeader(showIndex: true, showAlbum: true)
      .padding(.horizontal, 8)
  }

  // MARK: 歌曲表

  @ViewBuilder private var listPlaceholder: some View {
    if loading || !didLoad {
      HStack {
        Spacer()
        ProgressView()
          .scaleEffect(1.2)
          .padding(.vertical, 36)
        Spacer()
      }
    } else {
      EmptyStateView(
        title: errorText ?? "该榜单暂无数据",
        systemImage: "chart.bar.xaxis",
        description: "点击刷新重试",
        action: { Task { await load(force: true) } }
      )
    }
  }

  // MARK: 数据：先展示主页缓存预览（10 首），再拉完整榜单（50 首）

  private func load(force: Bool = false) async {
    guard let b = board else { return }
    if songs.isEmpty { songs = search.homeCharts[b.id] ?? [] }
    guard force || !didLoad else { return }
    loading = true
    defer { loading = false; didLoad = true }
    errorText = nil
    do {
      let full = try await HomeBoardFetcher.fetch(b, limit: 50)
      if full.isEmpty {
        if songs.isEmpty { errorText = "该榜单暂无数据" }
      } else {
        songs = full
        updatedAt = Date()
      }
    } catch {
      if songs.isEmpty { errorText = error.localizedDescription }
    }
  }

  private func playAll() {
    guard let first = songs.first else { return }
    player.play(first, in: songs)
  }

  private func playShuffle() {
    let l = songs.shuffled()
    guard let first = l.first else { return }
    player.play(first, in: l)
  }
}

// MARK: - 榜单详情歌曲行（排名/悬停播放 + 专辑 + 喜欢 + 时长）

// MARK: - 主页小组件

/// 随心听队列上下文；候选池 = 热榜 + 历史 + 收藏去重，以随机模式持续播放，不设抽取上限。
/// 后缀沿用 "all"，让旧版本已在播放的随机队列不被判为失效。
private let randomListenContextID = "random-listen.all"

private struct RandomListenModule: View {
  @Environment(SearchService.self) private var search
  @Environment(PlayerStore.self) private var player
  @Environment(LibraryStore.self) private var library
  @State private var isHovered = false
  // 封面旋转状态机：匀速锚点 + 暂停减速（角度由 spinAngle(at:) 纯函数推导，切换连续）
  @State private var spinBaseAngle: Double = 0
  @State private var spinAnchor: Date?
  @State private var decelStart: Date?
  @State private var decelFromAngle: Double = 0

  /// 悬停是否真的产生反馈（禁用时不给悬停色）
  private var isHot: Bool { isHovered && !isDisabled }

  private var rawFavoriteSongs: [MusicInfo] {
    library.playlists.first(where: { $0.id == "fav" })?.songs ?? []
  }

  private var pool: [MusicInfo] {
    uniqueSongs(search.hot + library.history + rawFavoriteSongs)
  }

  private var hasActiveQueue: Bool {
    player.queueContext == randomListenContextID && !player.queue.isEmpty
  }

  /// 候选为空且热榜失败：主按钮就地转为重试，不再另开次级按钮
  private var canRetryLoad: Bool {
    !hasActiveQueue && pool.isEmpty && search.error != nil && !search.hotLoading
  }

  private var currentName: String { player.current?.name ?? "" }

  /// 卡片的全部状态。图标、VoiceOver 值与悬停帮助共用它，避免多套并行判断。
  private enum Phase {
    case ready, poolLoading, poolEmpty, loadFailed, loading, playing, paused, failed

    /// 需要转圈的状态：图标位改用进度语义
    var showsProgress: Bool { self == .loading || self == .poolLoading }

    var symbol: String {
      switch self {
      case .ready: return "shuffle"
      case .poolLoading, .loading: return "hourglass"
      case .poolEmpty: return "music.note.list"
      case .loadFailed, .failed: return "exclamationmark.triangle.fill"
      case .playing: return "pause.fill"
      case .paused: return "play.fill"
      }
    }
  }

  private var phase: Phase {
    if hasActiveQueue {
      switch player.playbackState {
      case .loading: return .loading
      case .idle: return .paused // 预装待播（stage 后已装载未解析，等同暂停相位）
      case .failed: return .failed
      case .ready: return player.isPlaying ? .playing : .paused
      }
    }
    guard !pool.isEmpty else {
      if search.hotLoading { return .poolLoading }
      return search.error != nil ? .loadFailed : .poolEmpty
    }
    return .ready
  }

  private var isDisabled: Bool {
    if canRetryLoad { return false }
    return phase == .poolEmpty || phase == .poolLoading || phase == .loading
  }

  /// 全部文案都用在 VoiceOver / 悬停帮助上（画面上只有一个图标卡片，说明只走辅助功能与 tooltip）
  private var accessibilityText: String {
    switch phase {
    case .ready: return "随心听，开始随机播放"
    case .poolLoading: return "随心听，正在准备热榜"
    case .poolEmpty: return "随心听，候选为空，搜索或收藏过的歌曲会进入候选"
    case .loadFailed: return "随心听，\(search.error ?? "热榜加载失败")，点击重试"
    case .loading: return "随心听，正在准备「\(currentName)」"
    case .playing: return "随心听，暂停「\(currentName)」"
    case .paused: return "随心听，继续播放「\(currentName)」"
    case .failed: return "随心听，\(player.status)，点击重试"
    }
  }

  private var helpText: String {
    switch phase {
    case .ready: return "随心听：随机挑一首开始，之后每首都重新随机"
    case .loadFailed: return "重新加载热榜"
    case .poolEmpty: return "候选为空，搜索或收藏过的歌曲会进入候选"
    case .poolLoading: return "热榜就绪后即可随机播放"
    case .loading: return "音源解析完成后会自动开始播放"
    case .playing: return "暂停当前随机队列"
    case .paused: return "继续播放当前随机队列"
    case .failed: return "重试播放「\(currentName)」"
    }
  }

  private var controlLabel: String {
    switch phase {
    case .ready, .poolEmpty, .poolLoading: return "随机播放"
    case .loadFailed: return "重试热榜"
    case .loading: return "正在准备"
    case .playing: return "暂停"
    case .paused: return "继续播放"
    case .failed: return "重试播放"
    }
  }

  /// 当前歌曲封面（有当前歌曲即显示，随其切换；无则图标盘）
  private var coverURLString: String? {
    guard let url = player.current?.picUrl, !url.isEmpty else { return nil }
    return url
  }

  private var isSpinning: Bool { spinAnchor != nil || decelStart != nil }

  /// 旋转角（30°/s）：进入播放 1s 加速、暂停 0.8s 减速到静止，锚点切换保证角度连续
  private func spinAngle(at date: Date) -> Double {
    if let spinAnchor {
      let t = date.timeIntervalSince(spinAnchor)
      let ramp = 1.0
      let dist = t < ramp ? 30 * (t * t / (2 * ramp)) : 30 * (ramp / 2 + (t - ramp))
      return spinBaseAngle + dist
    }
    if let decelStart {
      let t = date.timeIntervalSince(decelStart)
      let decel = 0.8
      let dist = t >= decel ? 30 * decel / 2 : 30 * (t - t * t / (2 * decel))
      return decelFromAngle + dist
    }
    return spinBaseAngle
  }

  /// 封面盘：旋转封面（静止层的高光/描边/主轴点不参与旋转）+ 阴影；无封面时为静态 shuffle 图标盘
  private var spinningDisc: some View {
    ZStack {
      Group {
        if isSpinning {
          TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            discCover.rotationEffect(.degrees(spinAngle(at: timeline.date)))
          }
        } else {
          discCover.rotationEffect(.degrees(spinBaseAngle))
        }
      }
      .shadow(color: Color.black.opacity(0.45), radius: 12, y: 5)
      Circle()
        .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0)], startPoint: .top, endPoint: .center))
        .frame(width: 124, height: 124)
      Circle()
        .stroke(Color.white.opacity(0.18), lineWidth: 1)
        .frame(width: 124, height: 124)
      Circle()
        .fill(Theme.bg)
        .frame(width: 10, height: 10)
        .overlay { Circle().stroke(Color.white.opacity(0.35), lineWidth: 1) }
    }
    .frame(width: 124, height: 124)
    .scaleEffect(isHovered && !isDisabled ? 1.03 : 1)
    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: isHovered)
    .allowsHitTesting(false)
  }

  private var discCover: some View {
    Group {
      if let url = coverURLString {
        CoverThumb(url: url, size: 124, cornerRadius: 62)
          .id(url)
          .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
      } else {
        ZStack {
          Circle().fill(Theme.field)
          Image(systemName: "shuffle")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(Theme.accentText)
        }
        .frame(width: 124, height: 124)
      }
    }
    .animation(.easeInOut(duration: 0.3), value: coverURLString)
  }

  var body: some View {
    Button(action: performPrimaryAction) {
      ZStack {
        // 底层：卡片填充色（背景 .background 提供）；中层：旋转封面盘（播放旋转、暂停静止保留角度）
        spinningDisc
          .padding(6)
        // 顶层：进度/失败/禁用仍需图标化状态语义（不靠颜色单独传达）
        if phase.showsProgress {
          ProgressView()
            .controlSize(.regular)
            .tint(Theme.text)
        } else if phase == .loadFailed || phase == .failed {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.45)))
        } else if isDisabled {
          Image(systemName: phase.symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.35)))
        }
      }
      .frame(width: 168, height: 168)
      .background(
        RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
          .fill(isHot ? Theme.cardHover : Theme.card)
      )
      // 不加 clipShape：会把封面盘阴影齐卡片边缘截断。背景圆角矩形自身已收角，
      // 盘面与状态图标均居中不溢出，无需外层裁剪
      .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
    .onHover { isHovered = $0 && !isDisabled }
    .focusEffectDisabled()
    .help(helpText)
    .accessibilityLabel(accessibilityText)
    .accessibilityValue(controlLabel)
    .accessibilityHint(controlLabel)
    .onChange(of: phase) { _, newPhase in
      if newPhase == .playing {
        spinBaseAngle = spinAngle(at: Date())
        spinAnchor = Date()
        decelStart = nil
      } else if spinAnchor != nil {
        decelFromAngle = spinAngle(at: Date())
        decelStart = Date()
        spinAnchor = nil
      }
    }
    .task(id: decelStart) {
      guard decelStart != nil else { return }
      try? await Task.sleep(nanoseconds: 900_000_000)
      guard let started = decelStart, Date().timeIntervalSince(started) >= 0.8 else { return }
      spinBaseAngle = spinAngle(at: Date())
      decelStart = nil
    }
    .task { stageFirstSongIfNeeded() }
    .onChange(of: pool.first?.id) { _, _ in stageFirstSongIfNeeded() }
    // 预留阴影溢出空间：盘面阴影会越过卡片下沿，留白避免被 LazyVStack 单元格裁断
    .padding(.bottom, 10)
  }

  private func uniqueSongs(_ songs: [MusicInfo]) -> [MusicInfo] {
    var seen = Set<String>()
    return songs.filter { seen.insert($0.id).inserted }
  }

  /// 默认预装：候选池就绪且尚无当前歌曲时，把首曲装入随机队列并保持暂停（不解析、不播放、不写历史）；
  /// 用户已在播放其他内容（current 非 nil）时不夺队列。
  private func stageFirstSongIfNeeded() {
    guard !hasActiveQueue, player.current == nil, let first = pool.first else { return }
    player.mode = .shuffle
    player.stage(first, in: pool, context: randomListenContextID)
  }

  private func performPrimaryAction() {
    if canRetryLoad {
      Task { await search.loadHot() }
      return
    }
    if hasActiveQueue {
      player.toggle()
      return
    }
    guard let first = pool.randomElement() else { return }
    // 随机模式以整个候选池为队列：每次换歌重新随机，听不结束、不用数数量
    player.mode = .shuffle
    player.play(first, in: pool, context: randomListenContextID)
  }
}

// MARK: - 榜单卡片拖拽排序（纯前端：落点卡片 dropEntered 实时换位，顺序持久化在 SearchService）

private struct BoardDropDelegate: DropDelegate {
  let target: HomeBoard
  @Binding var dragging: HomeBoard?
  let onMove: (HomeBoard, HomeBoard) -> Void

  func dropEntered(info: DropInfo) {
    guard let dragging, dragging.id != target.id else { return }
    onMove(dragging, target)
  }

  func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

  func performDrop(info: DropInfo) -> Bool {
    dragging = nil
    return true
  }
}

private struct HomeBoardCard: View {
  @Environment(PlayerStore.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var board: HomeBoard
  var songs: [MusicInfo]
  /// 单榜请求失败原因；nil = 未预取/正常返回，占位文案据此区分"点击进入查看"与"点击进入重试"
  var errorText: String?
  var ageText: String?
  var action: () -> Void
  @State private var isHovered = false
  @FocusState private var isFocused: Bool

  private var tint: Color {
    switch board.category {
    case "推荐": return .red
    case "飙升": return .orange
    case "新歌": return .blue
    case "风格": return .purple
    case "场景": return .teal
    default: return Theme.accentText
    }
  }

  private var symbol: String {
    switch board.category {
    case "推荐": return "flame.fill"
    case "飙升": return "chart.line.uptrend.xyaxis"
    case "新歌": return "music.note"
    case "风格": return "guitars"
    case "场景": return "sparkles"
    default: return "music.note.list"
    }
  }

  var body: some View {
    ZStack(alignment: .trailing) {
      // 底层：整卡导航按钮（进详情）
      Button(action: action) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 6) {
            Text(board.name)
              .font(Theme.body(.semibold))
              .foregroundStyle(Theme.text)
              .lineLimit(1)
            if !board.category.isEmpty {
              Text(board.category)
                .font(Theme.caption(.semibold))
                .foregroundStyle(Theme.accentText)
            }
          }

          HStack(spacing: 12) {
            cover
            VStack(alignment: .leading, spacing: 5) {
              if songs.isEmpty {
                Text(errorText == nil ? "点击进入查看" : "点击进入重试")
                  .font(Theme.caption())
                  .foregroundStyle(Theme.text2)
              } else {
                ForEach(Array(songs.prefix(3).enumerated()), id: \.element.id) { i, s in
                  HStack(spacing: 6) {
                    Text("\(i + 1)")
                      .font(Theme.caption(.bold))
                      .foregroundStyle(Theme.accentText)
                    Text("\(s.name) - \(s.singer)")
                      .font(Theme.caption())
                      .foregroundStyle(Theme.text2)
                      .lineLimit(1)
                  }
                }
              }
            }
            .frame(height: 56, alignment: .top)
            Spacer(minLength: 0)
            // 占位，避免文案被悬浮键遮挡
            Color.clear.frame(width: 40, height: 40)
          }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
      }
      .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.985))
      .focused($isFocused)
      .accessibilityAction(named: "播放榜单") {
        guard let first = songs.first else { return }
        player.play(first, in: songs)
      }

      // 顶层：悬浮绿播放键（同级 Button，命中互斥，只播放不导航）
      if (isHovered || isFocused) && !songs.isEmpty {
        Button {
          guard let first = songs.first else { return }
          player.play(first, in: songs)
        } label: {
          Image(systemName: "play.fill")
            .font(Theme.body(.bold))
            .foregroundStyle(Theme.textOnAccent)
            .frame(width: 44, height: 44)
            .glassEffect(.regular.tint(Theme.accentHover).interactive(), in: Circle())
        }
        .buttonStyle(.plain)
        .help("播放「\(board.name)」")
        .padding(.trailing, 14)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        .fill(isHovered || isFocused ? Theme.cardHover : Theme.card)
    )
    .overlay(
      RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        .stroke(Theme.separator.opacity(isHovered ? 1 : 0), lineWidth: 1)
    )
    .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
    .animation(Motion.hover(reduceMotion), value: isHovered)
    .animation(Motion.hover(reduceMotion), value: isFocused)
    .onHover { isHovered = $0 }
  }

  @ViewBuilder private var cover: some View {
    if let url = board.pic ?? songs.first?.picUrl {
      CoverThumb(url: url, size: 76, cornerRadius: Theme.radiusCard)
    } else {
      RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        .fill(LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .frame(width: 76, height: 76)
        .overlay {
          Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(.white.opacity(0.92))
        }
    }
  }
}

private struct HomeSectionHeader: View {
  var title: String
  var actionTitle: String?
  var action: (() -> Void)?

  var body: some View {
    HStack {
      Text(title)
        .font(Theme.title())
        .foregroundStyle(Theme.text)
      Spacer()
      if let actionTitle, let action {
        Button(actionTitle, action: action)
          .buttonStyle(.link)
          .tint(Theme.accentText)
          .controlSize(.small)
      }
    }
  }
}
