import SwiftUI
import Observation

// MARK: - Spotify 双外观 UI：侧栏 + 内容区 + 全宽底部播放条（外观由设置驱动）

// MARK: - 主框架 (ContentView)：侧栏 + 内容 + 全宽播放条
struct ContentView: View {
  @Environment(AppState.self) private var state
  @Environment(LibraryStore.self) private var library
  @Environment(SearchService.self) private var search
  @State private var sel: SideItem = .home
  @State private var backStack: [SideItem] = []
  @State private var forwardStack: [SideItem] = []
  @State private var historyNavTarget: SideItem?
  @State private var scriptErrorBanner: SourceUpdateBanner?
  @State private var navDirection: Edge = .trailing
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private func goBack() {
    guard !backStack.isEmpty else { return }
    let prev = backStack.removeLast()
    forwardStack.append(sel)
    historyNavTarget = prev
    navDirection = .leading
    sel = prev
  }

  private func goForward() {
    guard !forwardStack.isEmpty else { return }
    let next = forwardStack.removeLast()
    backStack.append(sel)
    historyNavTarget = next
    navDirection = .trailing
    sel = next
  }

  var body: some View {
    @Bindable var search = search
    VStack(spacing: 0) {
      // 脚本错误/更新横幅
      if let banner = scriptErrorBanner {
        SourceUpdateBannerView(banner: banner) {
          scriptErrorBanner = nil
          state.api.updateAlert = nil
        }
      }
      
      // 系统分栏：侧边栏自动 adopt Liquid Glass 浮动形态；播放条浮于详情底部（玻璃层）
      NavigationSplitView {
        SidebarView(sel: $sel)
          .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 300)
      } detail: {
        ZStack {
          detail
            .id(sel)
            .transition(reduceMotion ? .opacity : .asymmetric(
              insertion: .move(edge: navDirection).combined(with: .opacity),
              removal: .move(edge: navDirection == .trailing ? .leading : .trailing).combined(with: .opacity)
            ))
            // 播放条悬浮详情底部：给区内 ScrollView/Form 统一加底部内容让位，
            // 滚到底时末行停在播放条上方，不被遮挡（详见 PlayerBar.clearance）；
            // macOS List 不支持 contentMargins，各 List 页末尾以透明垫高行兜底
            .contentMargins(.bottom, PlayerBar.clearance, for: .scrollContent)
          VStack(spacing: 0) {
            Spacer()
            PlayerBar(sel: $sel)
              .padding(.leading, 14)
              // 右侧多让出滚动条槽位，避免播放条圆角贴住纵向滚动条拇指
              .padding(.trailing, 24)
              .padding(.bottom, PlayerBar.bottomPadding)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.backgroundExtensionEffect())
        .clipped()
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9), value: sel)
        .glassScrollEdges(.bottom)
      }
    }
    .preferredColorScheme(state.appearanceMode.colorScheme)
    // 工具栏搜索框等 AppKit 控件 focus 时不画系统边框（焦点无可见指示为产品取舍）
    .suppressFocusRing()
    // 源脚本更新提示统一走顶部横幅（SourceUpdateBannerView）：
    // onChange 兜运行中收到的 alert，onAppear 兜视图安装前已存在的 alert
    .onChange(of: state.api.updateAlert) { _, newAlert in
      // nil（如重载清源时）同步收起横幅；非 nil 显示新提示
      scriptErrorBanner = newAlert.map { SourceUpdateBanner(message: $0.log, updateUrl: $0.updateUrl) }
    }
    .onAppear {
      if let alert = state.api.updateAlert {
        scriptErrorBanner = SourceUpdateBanner(message: alert.log, updateUrl: alert.updateUrl)
      }
    }
    .toolbar {
      ToolbarItem(placement: .navigation) {
        HStack(spacing: 6) {
          Button(action: goBack) {
            Image(systemName: "chevron.left")
              .frame(width: 32, height: 32)
              .contentShape(Rectangle())
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.9))
          .disabled(backStack.isEmpty)
          .help("后退")
          .accessibilityLabel("后退")

          Button(action: goForward) {
            Image(systemName: "chevron.right")
              .frame(width: 32, height: 32)
              .contentShape(Rectangle())
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.9))
          .disabled(forwardStack.isEmpty)
          .help("前进")
          .accessibilityLabel("前进")
        }
      }

    }
    // 工具栏底透明：内容背景（backgroundExtensionEffect）延伸其下，滚动边缘渐隐无硬裁断线
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    // 系统搜索：工具栏玻璃搜索域 + 系统建议呈现（替代自绘搜索栏与下拉浮层）
    .searchable(text: $search.keyword, placement: .toolbar)
    .searchSuggestions {
      ForEach(search.suggestions.prefix(8), id: \.self) { word in
        Button(word) {
          search.clearSuggestions()
          search.keyword = word
          sel = .search
          Task { await search.searchAll(keyword: word) }
        }
      }
    }
    .onSubmit(of: .search) {
      search.clearSuggestions()
      let kw = search.keyword
      sel = .search
      Task {
        if search.searchMode == .songlists {
          await search.searchSonglists(keyword: kw)
        } else {
          await search.searchAll(keyword: kw)
        }
      }
    }
    // 输入触发 mg 搜索提示（250ms 防抖，防抖在 SearchService 内）
    .onChange(of: search.keyword) { _, kw in
      if kw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        search.clearSuggestions()
      } else {
        search.suggest(kw)
      }
    }
    .task { await state.reloadSource() }
    .onChange(of: state.api.activeSourceId) { _, _ in
      Task { await state.reloadSource() }
    }
    .onChange(of: sel) { old, new in
      if historyNavTarget == new {
        historyNavTarget = nil
      } else {
        navDirection = .trailing
        backStack.append(old)
        forwardStack.removeAll()
      }
    }
  }

  @ViewBuilder private var detail: some View {
    switch sel {
    case .home: HomeView(sel: $sel)
    case .search: SearchView(sel: $sel)
    case .songlists: SonglistBrowseView(sel: $sel)
    case .songlistDetail(let item, let source): SonglistDetailView(item: item, source: source)
    case .nowPlaying: NowPlayingView(sel: $sel)
    case .history: HistoryView()
    case .downloads: DownloadsView()
    case .source: SourceSettingsView()
    case .playlist(let id): PlaylistView(playlistId: id)
    case .board(let id): BoardDetailView(boardId: id, sel: $sel)
    }
  }
}

