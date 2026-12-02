import SwiftUI

// MARK: - 侧栏（纯黑 + Spotify 导航行）
struct SidebarView: View {
  @Environment(LibraryStore.self) private var library
  @Binding var sel: SideItem

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        navLabel("发现")
        navRow(.home, title: "主页", icon: "house.fill")
        navRow(.search, title: "搜索", icon: "magnifyingglass")
        navRow(.songlists, title: "歌单", icon: "square.grid.2x2")
        navRow(.nowPlaying, title: "正在播放", icon: "play.circle.fill")
        navRow(.source, title: "音源设置", icon: "dot.radiowaves.left.and.right")

        navLabel("我的音乐")
        ForEach(library.playlists) { pl in
          navRow(.playlist(pl.id), title: pl.name, icon: pl.id == "fav" ? "heart.fill" : "music.note.list")
        }
        navRow(.history, title: "最近播放", icon: "clock")
        navRow(.downloads, title: "下载", icon: "arrow.down.circle")

        Spacer(minLength: 24)
      }
      .padding(.bottom, 12)
    }
    .background(Theme.sidebar)
  }

  private func navLabel(_ title: String) -> some View {
    Text(title)
      .font(Theme.caption(.bold))
      .foregroundStyle(Theme.text2)
      .tracking(0.4)
      .padding(.horizontal, Theme.spaceMD)
      .padding(.top, 14)
      .padding(.bottom, 4)
  }

  private func navRow(_ item: SideItem, title: String, icon: String) -> some View {
    let active = sel == item
    return Button {
      sel = item
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(Theme.body())
          .frame(width: 18)
        Text(title)
          .font(Theme.body(active ? .semibold : .medium))
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .foregroundStyle(active ? Theme.text : Theme.text2)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
      .background(
        RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
          .fill(active ? Theme.navHover : Color.clear)
      )
      // 激活指示器：选中项左侧出现强调色竖条，提供明确的空间定位（wayfinding）
      .overlay(alignment: .leading) {
        if active {
          Capsule()
            .fill(Theme.accent)
            .frame(width: 3, height: 16)
            .padding(.leading, 2)
        }
      }
    }
    .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.98))
    .appFocusRing(cornerRadius: Theme.radiusRow)
    .padding(.horizontal, 10)
    .padding(.vertical, 2)
  }
}

