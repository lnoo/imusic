import SwiftUI

struct PlayAllButton: View {
  var count: Int
  var action: () -> Void

  private var isEnabled: Bool { count > 0 }
  private var helpText: String {
    isEnabled ? "按列表顺序播放这 \(count) 首歌曲" : "列表为空"
  }

  var body: some View {
    Button(action: action) {
      Label("播放全部", systemImage: "play.fill")
        .font(Theme.body(.semibold))
    }
    .buttonStyle(.glassProminent)
    .tint(Theme.accent)
    .disabled(!isEnabled)
    .help(helpText)
    .accessibilityLabel("播放全部")
    .accessibilityHint(helpText)
  }
}

struct SongTableHeader: View {
  var showIndex: Bool = false
  var showAlbum: Bool = false

  var body: some View {
    HStack(spacing: 12) {
      if showIndex {
        Text("#")
          .frame(width: 28, alignment: .leading)
        Color.clear.frame(width: 40, height: 12)
      } else {
        Color.clear.frame(width: 40, height: 12)
      }
      Text("标题")
        .frame(maxWidth: .infinity, alignment: .leading)
      if showAlbum {
        Text("专辑")
          .frame(width: 180, alignment: .leading)
      }
      Text("时长")
        .frame(width: 40, alignment: .trailing)
      Image(systemName: "heart")
        .frame(width: 24, alignment: .center)
      Color.clear.frame(width: 24, height: 12) // play
      Color.clear.frame(width: 24, height: 12) // menu
    }
    .font(Theme.caption())
    .foregroundStyle(Theme.text2)
    .padding(.horizontal, 12)
    .accessibilityHidden(true) // 纯装饰表头；每行的无障碍标签已自描述
    .padding(.bottom, 8)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Theme.separator)
        .frame(height: 1)
    }
  }
}

