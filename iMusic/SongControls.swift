import SwiftUI

struct PlayAllButton: View {
  var count: Int
  var action: () -> Void
  @State private var isHovered = false

  private var isEnabled: Bool { count > 0 }
  private var helpText: String {
    isEnabled ? "按列表顺序播放这 \(count) 首歌曲" : "列表为空"
  }

  var body: some View {
    Button(action: action) {
      Label("播放全部", systemImage: "play.fill")
        .font(Theme.body(.semibold))
        .frame(minWidth: 92, minHeight: 40)
    }
    .buttonStyle(PlayAllButtonStyle(hovered: isHovered))
    .disabled(!isEnabled)
    .onHover { isHovered = $0 && isEnabled }
    .help(helpText)
    .accessibilityLabel("播放全部")
    .accessibilityHint(helpText)
  }
}

private struct PlayAllButtonStyle: ButtonStyle {
  var hovered: Bool
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let fill: Color
    if !isEnabled {
      fill = Theme.cardHover
    } else if configuration.isPressed {
      fill = Theme.accent.opacity(0.82)
    } else {
      fill = hovered ? Theme.accentHover : Theme.accent
    }

    return configuration.label
      .foregroundStyle(isEnabled ? Theme.sidebar : Theme.text2)
      .background(
        RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
          .fill(fill)
      )
      .opacity(isEnabled ? 1 : 0.72)
      .scaleEffect(configuration.isPressed ? 0.98 : 1)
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

