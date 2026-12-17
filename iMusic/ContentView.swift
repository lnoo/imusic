import SwiftUI
import Observation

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

  private var detailIsList: Bool {
    switch sel {
    case .playlist(_), .board(_), .songlistDetail(_, _), .history, .downloads: true
    case .home, .search, .songlists, .nowPlaying, .source: false
    }
  }

  var body: some View {
    @Bindable var search = search
    VStack(spacing: 0) {
      if let banner = scriptErrorBanner {
        SourceUpdateBannerView(banner: banner) {
          scriptErrorBanner = nil
          state.api.updateAlert = nil
        }
      }
      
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
            .detailBottomMargin(!detailIsList)
          VStack(spacing: 0) {
            Spacer()
            PlayerBar(sel: $sel)
              .padding(.leading, 14)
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
    .suppressFocusRing()
    .warmUpTextInput()
    .onChange(of: state.api.updateAlert) { _, newAlert in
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
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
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

private extension View {
  @ViewBuilder func detailBottomMargin(_ enabled: Bool) -> some View {
    if enabled {
      contentMargins(.bottom, PlayerBar.clearance, for: .scrollContent)
    } else {
      self
    }
  }
}

