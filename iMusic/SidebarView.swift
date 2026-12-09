import SwiftUI

// MARK: - 侧栏（系统 List 选择模型：玻璃选中高亮与键盘导航由系统提供）
struct SidebarView: View {
  @Environment(LibraryStore.self) private var library
  @Binding var sel: SideItem

  var body: some View {
    List(selection: $sel) {
      Section("发现") {
        navRow(.home, title: "主页", icon: "house.fill")
        navRow(.search, title: "搜索", icon: "magnifyingglass")
        navRow(.songlists, title: "歌单", icon: "square.grid.2x2")
        navRow(.nowPlaying, title: "正在播放", icon: "play.circle.fill")
        navRow(.source, title: "设置", icon: "gearshape")
      }
      Section("我的音乐") {
        ForEach(library.playlists) { pl in
          navRow(.playlist(pl.id), title: pl.name, icon: pl.id == "fav" ? "heart.fill" : "music.note.list")
        }
        navRow(.history, title: "最近播放", icon: "clock")
        navRow(.downloads, title: "下载", icon: "arrow.down.circle")
      }
    }
    .listStyle(.sidebar)
    .glassScrollEdges(.top)
  }

  private func navRow(_ item: SideItem, title: String, icon: String) -> some View {
    Label(title, systemImage: icon)
      .tag(item)
  }
}
