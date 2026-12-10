import SwiftUI

// MARK: - 歌单 / 历史 / 下载视图
struct PlaylistView: View {
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerStore.self) private var player
  @Environment(DownloadStore.self) private var downloads
  var playlistId: String
  @State private var newName = ""
  @State private var renaming = false
  @State private var selectedSongID: String?

  var body: some View {
    if let pl = library.playlists.first(where: { $0.id == playlistId }) {
      VStack(spacing: 0) {
        HStack(alignment: .center, spacing: 16) {
          if let cover = pl.songs.first?.picUrl {
            CoverThumb(url: cover, size: 96, cornerRadius: Theme.radiusCover)
              .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
          } else {
            RoundedRectangle(cornerRadius: Theme.radiusCover, style: .continuous)
              .fill(LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.cardHover], startPoint: .topLeading, endPoint: .bottomTrailing))
              .frame(width: 96, height: 96)
              .overlay {
                Image(systemName: playlistId == "fav" ? "heart.fill" : "music.note.list")
                  .font(.system(size: 32))
                  .foregroundStyle(.white.opacity(0.9))
              }
          }

          VStack(alignment: .leading, spacing: 3) {
            Text(pl.name)
              .font(Theme.display())
              .tracking(Theme.tracking(for: 32))
              .foregroundStyle(Theme.text)
            Text("\(pl.songs.count) 首")
              .font(Theme.body())
              .foregroundStyle(Theme.text2)
          }

          Spacer()

          PlayAllButton(count: pl.songs.count, action: playAll)

          if playlistId != "fav" {
            VStack(spacing: 8) {
              Button("重命名") { renaming = true }
                .controlSize(.small)
              Button("删除歌单", role: .destructive) { library.deletePlaylist(playlistId) }
                .controlSize(.small)
            }
          }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 14)
        .background(
          LinearGradient(
            colors: [Theme.cardHover.opacity(0.55), Theme.bg],
            startPoint: .top,
            endPoint: .bottom
          )
        )

        if pl.songs.isEmpty {
          EmptyStateView(
            title: "歌单为空",
            systemImage: "music.note.list",
            description: "从搜索结果或推荐榜单右键添加歌曲"
          )
        } else {
          SongTableHeader()
            .padding(.horizontal, 16)
            .padding(.top, 8)

          List(selection: $selectedSongID) {
            ForEach(Array(pl.songs.enumerated()), id: \.element.id) { i, song in
              SongRow(song: song, queue: pl.songs, playlistId: playlistId, showIndex: i + 1, inSystemList: true)
                .tag(song.id)
                .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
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
          .listStyle(.plain)
          .scrollContentBackground(.hidden)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Theme.bg)
      .alert("重命名", isPresented: $renaming) {
        TextField("歌单名", text: $newName)
        Button("确定") { if !newName.isEmpty { library.renamePlaylist(playlistId, newName) } }
        Button("取消", role: .cancel) {}
      }
    } else {
      EmptyStateView(
        title: "歌单不存在",
        systemImage: "exclamationmark.triangle",
        description: ""
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Theme.bg)
    }
  }

  private func playAll() {
    guard let songs = library.playlists.first(where: { $0.id == playlistId })?.songs,
          let first = songs.first else { return }
    player.play(first, in: songs)
  }
}

struct HistoryView: View {
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerStore.self) private var player
  @State private var selectedSongID: String?

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("最近播放")
          .font(Theme.titleLG(.bold))
          .tracking(Theme.tracking(for: 24))
          .foregroundStyle(Theme.text)
        Spacer()
        if !library.history.isEmpty {
          PlayAllButton(count: library.history.count, action: playAll)
          Button("清空历史", role: .destructive) { library.history.removeAll() }
            .controlSize(.small)
        }
      }
      .padding(.horizontal, 24)
      .padding(.top, 20)
      .padding(.bottom, 12)

      if library.history.isEmpty {
        EmptyStateView(
          title: "暂无播放历史",
          systemImage: "clock",
          description: "播放过的歌曲将自动记录于此"
        )
      } else {
        SongTableHeader()
          .padding(.horizontal, 16)

        List(selection: $selectedSongID) {
          ForEach(Array(library.history.enumerated()), id: \.element.id) { i, song in
            SongRow(song: song, queue: library.history, showIndex: i + 1, inSystemList: true)
              .tag(song.id)
              .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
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
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
  }

  private func playAll() {
    guard let first = library.history.first else { return }
    player.play(first, in: library.history)
  }
}

struct DownloadsView: View {
  @Environment(DownloadStore.self) private var downloads

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("下载管理")
          .font(Theme.titleLG(.bold))
          .tracking(Theme.tracking(for: 24))
          .foregroundStyle(Theme.text)
        Spacer()
        Text("~/Music/iMusic")
          .font(.caption)
          .foregroundStyle(Theme.text2)
          .textSelection(.enabled)
      }
      .padding(.horizontal, 24)
      .padding(.top, 20)
      .padding(.bottom, 12)

      if downloads.tasks.isEmpty {
        EmptyStateView(
          title: "暂无下载任务",
          systemImage: "arrow.down.circle",
          description: "可在歌曲右键菜单中选择「下载」"
        )
      } else {
        List {
          ForEach(downloads.tasks) { t in
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                Text("\(t.song.name) - \(t.song.singer)")
                  .foregroundStyle(Theme.text)
                  .lineLimit(1)
                Text(t.state)
                  .font(.caption)
                  .foregroundStyle(Theme.text2)
              }
              Spacer()
              ProgressView(value: t.progress)
                .frame(width: 140)
              if t.progress < 1, t.state.hasPrefix("下载中") {
                Button("取消", role: .destructive) { downloads.cancel(t.id) }
                  .controlSize(.small)
              }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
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
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
  }
}

