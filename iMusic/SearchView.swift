import SwiftUI

// MARK: - 搜索页 (SearchView)：单曲（多源聚合）/ 歌单（songlistSearch）两个 Tab
struct SearchView: View {
  @Environment(SearchService.self) private var search
  @Environment(PlayerStore.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(DownloadStore.self) private var downloads
  @Binding var sel: SideItem

  var body: some View {
    @Bindable var search = search
    // 每轮搜索发起（session+1）与结束（searching 翻回 false）都会变 → 驱动列表滚回顶部
    let scrollToken = search.searchSession * 2 + (search.searching ? 1 : 0)
    VStack(spacing: 0) {
      modePicker
        .padding(.top, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)

      switch search.searchMode {
      case .songs: songsSection(scrollToken: scrollToken)
      case .songlists: songlistsSection
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
    .onChange(of: search.searchMode) { _, _ in
      // 切 Tab 时若已有关键词立即按新模式补拉（单曲结果在提交时已就绪）
      Task {
        if search.searchMode == .songlists, !search.keyword.isEmpty, search.slResults.isEmpty {
          await search.searchSonglists(keyword: search.keyword)
        }
      }
    }
  }

  // MARK: 单曲 / 歌单 切换

  private var modePicker: some View {
    TabPillBar(
      items: SearchService.SearchMode.allCases.map { .init(id: $0, label: $0.rawValue) },
      selection: Binding(
        get: { search.searchMode },
        set: { new in Task { await search.setSearchMode(new) } }
      )
    )
    .accessibilityLabel("搜索类型")
  }

  // MARK: 热门搜索词（无关键词时展示；对齐 online-metadata 五源 hotSearch，失败回退静态词）

  private var hotWordsView: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("热门搜索")
            .font(Theme.titleLG(.bold))
            .foregroundStyle(Theme.text)
          if search.hotWordsLoading { ProgressView().controlSize(.small) }
          Spacer()
          Picker("热词来源", selection: Binding(
            get: { search.suggestSource },
            set: { search.suggestSource = $0 }
          )) {
            ForEach([MusicSource.kw, .kg, .tx, .wy, .mg], id: \.self) { src in
              Text(SourceRegistry.capability(id: src.rawValue)?.displayName ?? src.rawValue).tag(src)
            }
          }
          .pickerStyle(.menu)
          .labelsHidden()
          .tint(Theme.accentText)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)

        FlowChips(items: search.hotWords) { word in
          search.clearSuggestions()
          search.keyword = word
          Task { await search.searchAll(keyword: word) }
        }
        .padding(.horizontal, 24)
      }
      .padding(.bottom, 20)
      .frame(maxWidth: .infinity, alignment: .leading)
      .glassScrollEdges()
    }
    .task { await search.loadHotWords() }
  }

  // MARK: 单曲结果（多源聚合）

  private func songsSection(scrollToken: Int) -> some View {
    Group {
      if search.results.isEmpty && !search.searching {
        if search.keyword.isEmpty {
          hotWordsView  // 无关键词：热门搜索词
        } else {
          EmptyStateView(
            title: "未找到相关歌曲",
            systemImage: "magnifyingglass",
            description: "尝试更换关键词，或切到「歌单」搜索"
          )
        }
      } else {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text("搜索结果")
              .font(Theme.titleLG(.bold))
              .foregroundStyle(Theme.text)
            Text("\(search.results.count) 首")
              .font(Theme.body(.regular))
              .foregroundStyle(Theme.text2)
            Spacer()
          }
          .padding(.horizontal, 24)
          .padding(.top, 20)
          .padding(.bottom, 12)

          SongTableHeader()
            .padding(.horizontal, 16)

          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(Array(search.results.enumerated()), id: \.element.id) { i, song in
                SongRow(song: song, queue: search.results, showIndex: i + 1)
                if i < search.results.count - 1 {
                  Rectangle()
                    .fill(Theme.separator)
                    .padding(.leading, 76)
                    .padding(.trailing, 12)
                    .frame(height: 1)
                }
              }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .glassScrollEdges()
            // 附件挂在滚动内容里才能拿到宿主 NSScrollView；token 变化即回顶
            .scrollToTop(token: scrollToken)
          }
          .overlay {
            if search.searching {
              ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
      }
    }
  }

  // MARK: 歌单结果（来源 chips + 卡片网格，点击进歌单详情）

  private var songlistsSection: some View {
    Group {
      if search.keyword.isEmpty {
        EmptyStateView(
          title: "搜索歌单",
          systemImage: "square.grid.2x2",
          description: "在顶部搜索框输入关键词"
        )
      } else if search.slSearching && search.slResults.isEmpty {
        VStack {
          Spacer()
          ProgressView()
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if search.slResults.isEmpty {
        EmptyStateView(
          title: search.slError ?? "未找到相关歌单",
          systemImage: "square.grid.2x2",
          description: search.slError == nil ? "换个来源或关键词试试" : "点击重试",
          action: search.slError == nil ? nil : { Task { await search.searchSonglists(keyword: search.keyword) } }
        )
      } else {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text("歌单结果")
              .font(Theme.titleLG(.bold))
              .foregroundStyle(Theme.text)
            Text("\(search.slResults.count) 个")
              .font(Theme.body(.regular))
              .foregroundStyle(Theme.text2)
            Spacer()
            sourceChips
          }
          .padding(.horizontal, 24)
          .padding(.top, 20)

          ScrollView {
            SonglistGrid(items: search.slResults) { item in
              openSonglist(item)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .glassScrollEdges()
          }
        }
      }
    }
  }

  /// 歌单搜索来源（kw/mg 无公开歌单接口，仅 wy/tx/kg）
  private var sourceChips: some View {
    HStack(spacing: 6) {
      ForEach(SonglistStore.searchableSources, id: \.rawValue) { src in
        let selected = search.slSourceId == src.rawValue
        Button {
          Task { await search.setSonglistSource(src.rawValue) }
        } label: {
          HStack(spacing: 4) {
            if selected {
              Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
            }
            Text(SourceRegistry.capability(id: src.rawValue)?.displayName ?? src.rawValue)
          }
          .font(Theme.caption(.semibold))
          .foregroundStyle(selected ? Theme.accentText : Theme.text2)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(
            RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
              .fill(selected ? Theme.navHover : Theme.card)
          )
        }
        .buttonStyle(.plain)
        .help("搜索\(SourceRegistry.capability(id: src.rawValue)?.displayName ?? src.rawValue)歌单")
        .accessibilityLabel("来源：\(SourceRegistry.capability(id: src.rawValue)?.displayName ?? src.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }

  private func openSonglist(_ item: ALSongListItem) {
    let source = search.slSourceId
    sel = .songlistDetail(item, source: source)
  }
}

