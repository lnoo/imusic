import SwiftUI

// MARK: - 歌曲行（表格式 + 悬浮）
struct SongRow: View {
  @Environment(PlayerStore.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(DownloadStore.self) private var downloads
  var song: MusicInfo
  var queue: [MusicInfo]
  var playlistId: String? = nil
  var showIndex: Int? = nil
  /// 自绘选中态（列表不再使用系统选中高亮，避免整行高饱和铺色）
  var isSelected: Bool = false
  var onSelect: (() -> Void)? = nil
  @State private var isHovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isCurrentPlaying: Bool {
    player.current?.id == song.id && player.isPlaying
  }
  private var isCurrent: Bool { player.current?.id == song.id }
  private var isInFavPlaylist: Bool {
    playlistId == "fav" && library.playlists.first(where: { $0.id == "fav" })?.songs.contains(where: { $0.id == song.id }) ?? false
  }

  var body: some View {
    HStack(spacing: 12) {
      if let idx = showIndex {
        ZStack {
          if isHovered || isCurrentPlaying {
            Button {
              player.play(song, in: queue)
            } label: {
              Image(systemName: isCurrentPlaying ? "speaker.wave.2.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.accentText)
            }
            .buttonStyle(.plain)
          } else {
            Text(String(format: "%02d", idx))
              .font(.system(size: 12, weight: .medium, design: .monospaced))
              .foregroundStyle(isCurrent || isSelected ? Theme.accentText : Theme.text2)
          }
        }
        .frame(width: 24)
      } else {
        ZStack {
          if isCurrentPlaying {
            Image(systemName: "speaker.wave.2.fill")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(Theme.accentText)
          } else {
            CoverThumb(url: song.picUrl, size: 40, cornerRadius: Theme.radiusCover)
              .accessibilityHidden(true)
          }
        }
        .frame(width: 40, height: 40)
      }

      if showIndex != nil {
        CoverThumb(url: song.picUrl, size: 40, cornerRadius: Theme.radiusCover)
          .accessibilityHidden(true)
      }

      VStack(alignment: .leading, spacing: 3) {
        Text(song.name)
          .font(Theme.body())
          .lineLimit(1)
          .foregroundStyle(isCurrent || isSelected ? Theme.accentText : Theme.text)

        // 显示专辑列时副行只留歌手，避免专辑名重复两次
        Text(showIndex != nil && !song.albumName.isEmpty ? song.singer : "\(song.singer) · \(song.albumName)")
          .font(Theme.bodySM())
          .foregroundStyle(Theme.text2)
          .lineLimit(1)
      }

      Spacer(minLength: 12)

      if !song.albumName.isEmpty && showIndex != nil {
        Text(song.albumName)
          .font(Theme.bodySM())
          .foregroundStyle(Theme.text2)
          .lineLimit(1)
          .frame(maxWidth: 180, alignment: .leading)
          .opacity(isHovered ? 1 : 0.85)
      }

      if let interval = song.interval, !interval.isEmpty {
        Text(interval)
          .font(Theme.monoCaption())
          .foregroundStyle(Theme.text2)
          .frame(width: 40, alignment: .trailing)
      }

      Button {
        if isLiked {
          library.remove(song, from: "fav")
        } else {
          library.add(song, to: "fav")
        }
      } label: {
        Image(systemName: isLiked ? "heart.fill" : "heart")
          .font(Theme.body())
          .foregroundStyle(isLiked ? Theme.accentText : (isHovered || isSelected ? Theme.text : Theme.text2))
          .frame(width: 26, height: 26)
          .contentShape(Rectangle())
      }
      .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.9))
      .opacity(isHovered || isLiked || isSelected ? 1 : 0.55)
      .frame(width: 24)
      .help(isLiked ? "从我喜欢中移除" : "加入我喜欢")
      .accessibilityLabel(isLiked ? "从我喜欢中移除" : "加入我喜欢")

      Button {
        // 当前曲目走播放/暂停切换，避免暂停键把歌曲重头播放
        if isCurrent {
          player.toggle()
        } else {
          player.play(song, in: queue)
        }
      } label: {
        Image(systemName: isCurrentPlaying ? "pause.circle.fill" : "play.circle.fill")
          .font(.system(size: 22))
          .foregroundStyle(isCurrentPlaying ? Theme.accentText : (isHovered || isSelected ? Theme.text : Theme.text2))
      }
      .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
      .help(isCurrentPlaying ? "暂停" : "播放")
      .accessibilityLabel(isCurrentPlaying ? "暂停" : "播放")

      Menu {
        ForEach(library.playlists) { pl in
          if pl.id == "fav" && isInFavPlaylist {
            Button("移除", role: .destructive) { library.remove(song, from: "fav") }
          } else if pl.id != "fav" || !isInFavPlaylist {
            Button("加入「\(pl.name)」") { library.add(song, to: pl.id) }
          }
        }
        Divider()
        Button("下载") {
          Task {
            if let url = await player.resolveUrlOnly(song) { downloads.enqueue(song, urlString: url) }
          }
        }
      } label: {
        Image(systemName: "ellipsis")
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
          .foregroundStyle(isHovered || isSelected ? Theme.text : Theme.text2)
      }
      .buttonStyle(.borderless)
      .opacity(isHovered || isSelected ? 1 : 0.6)
      .help("更多操作")
      .accessibilityLabel("更多操作：\(song.name)")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .background {
      // 仅悬停给底色；选中只做前景强调（标题/序号转强调色），不加背景与描边
      RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
        .fill(isHovered ? Theme.rowHover : Color.clear)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
    .onTapGesture {
      onSelect?()
      if isCurrent {
        // 当前曲目：播放中点击不重头再来，暂停态直接续播
        if !player.isPlaying { player.togglePlay(true) }
      } else {
        player.play(song, in: queue)
      }
    }
    .onHover { isHovered = $0 }
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .contextMenu {
      Button("播放") { player.play(song, in: queue) }
      Divider()
      Button(isLiked ? "移除喜欢" : "加入我喜欢") {
        if isLiked { library.remove(song, from: "fav") } else { library.add(song, to: "fav") }
      }
      ForEach(library.playlists.filter { $0.id != "fav" }) { pl in
        Button("加入「\(pl.name)」") { library.add(song, to: pl.id) }
      }
      Divider()
      Button("下载") {
        Task {
          if let url = await player.resolveUrlOnly(song) { downloads.enqueue(song, urlString: url) }
        }
      }
    }
  }

  private var isLiked: Bool {
    library.playlists.first(where: { $0.id == "fav" })?.songs.contains(where: { $0.id == song.id }) ?? false
  }
}

