import SwiftUI
import Observation

// MARK: - Spotify 深色 UI：纯黑侧栏 / #121212 内容区 / 全宽底部播放条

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
        }
      }
      
      HStack(spacing: 0) {
        SidebarView(sel: $sel)
          .frame(width: 232)

        Rectangle()
          .fill(Theme.separator)
          .frame(width: 1)

        ZStack {
          detail
            .id(sel)
            .transition(reduceMotion ? .opacity : .asymmetric(
              insertion: .move(edge: navDirection).combined(with: .opacity),
              removal: .move(edge: navDirection == .trailing ? .leading : .trailing).combined(with: .opacity)
            ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .clipped()
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9), value: sel)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      PlayerBar(sel: $sel)
        .zIndex(1)
    }
    .background(Theme.sidebar)
    .preferredColorScheme(.dark)
    // 源脚本更新提示统一走顶部横幅（SourceUpdateBannerView）：
    // onChange 兜运行中收到的 alert，onAppear 兜视图安装前已存在的 alert
    .onChange(of: state.api.updateAlert) { _, newAlert in
      if let alert = newAlert {
        scriptErrorBanner = SourceUpdateBanner(message: alert.log, updateUrl: alert.updateUrl)
      }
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

      ToolbarItem(placement: .primaryAction) {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(Theme.body())
            .foregroundStyle(Theme.text2)
          TextField("搜索歌曲、歌手、专辑", text: $search.keyword)
            .frame(width: 220)
            .onSubmit {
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
          // 输入触发 mg 搜索提示（250ms 防抖）
          .onChange(of: search.keyword) { _, kw in
            if kw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              search.clearSuggestions()
            } else {
              search.suggest(kw)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
          RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .fill(Theme.field)
        )
        // 搜索建议下拉（mg tipSearch）
        .overlay(alignment: .topLeading) {
          if search.showSuggestions, !search.suggestions.isEmpty {
            SuggestionsDropdown(items: search.suggestions) { word in
              search.clearSuggestions()
              search.keyword = word
              sel = .search
              Task { await search.searchAll(keyword: word) }
            }
            .offset(y: 36)
            .frame(width: 240, alignment: .leading)
            .zIndex(10)
          }
        }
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

