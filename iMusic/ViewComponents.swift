import SwiftUI
import AppKit

// MARK: - 源脚本更新横幅（engine 收到 lx.send('updateAlert') 时显示，如版本过低提醒）
struct SourceUpdateBanner: Identifiable, Equatable {
  let id = UUID()
  let message: String
  let updateUrl: String?
}

// MARK: - 源脚本更新横幅视图
struct SourceUpdateBannerView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let banner: SourceUpdateBanner
  let onDismiss: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "arrow.down.circle.fill")
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(Theme.accent)

      Text(banner.message)
        .font(Theme.caption())
        .foregroundStyle(Theme.text)
        .lineLimit(3)
        .frame(maxWidth: .infinity, alignment: .leading)

      if let urlStr = banner.updateUrl, let url = URL(string: urlStr) {
        Button("立即更新") {
          NSWorkspace.shared.open(url)
          onDismiss()
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.accent)
        .controlSize(.small)
      }

      Button {
        onDismiss()
      } label: {
        Image(systemName: "xmark")
          .font(Theme.bodySM(.medium))
          .foregroundStyle(Theme.text2)
      }
      .buttonStyle(.plain)
      .help("关闭")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(
      RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
        .fill(Theme.accent.opacity(0.12))
        .overlay(
          RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
            .stroke(Theme.accent.opacity(0.3), lineWidth: 1)
        )
    )
    .padding(.horizontal, 16)
    .padding(.top, 8)
    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
  }
}

struct EmptyStateView: View {
  let title: String
  let systemImage: String
  let description: String
  var action: (() -> Void)?

  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: systemImage)
        .font(.system(size: 32, weight: .medium))
        .foregroundStyle(Theme.text2)
        .frame(width: 72, height: 72)
        .background(Circle().fill(Theme.cardHover))
      Text(title)
        .font(Theme.title())
        .foregroundStyle(Theme.text)
      if !description.isEmpty {
        Text(description)
          .font(Theme.body(.regular))
          .foregroundStyle(Theme.text2)
          .multilineTextAlignment(.center)
      }
      if let action {
        Button("重试", action: action)
          .buttonStyle(.borderedProminent)
          .tint(Theme.accent)
          .padding(.top, 6)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(40)
  }
}

// MARK: - 通用 Tab 栏（扁平深色 + 播放绿选中态，贴左对齐，全宽底边线）
// 任何"单曲/歌单"式页内切换都可复用：传 (id, label) 列表 + 选中绑定 + 切换回调。
struct TabPillBar<ID: Hashable>: View {
  struct Item: Hashable {
    let id: ID
    let label: String
  }
  let items: [Item]
  @Binding var selection: ID
  var onSelect: (ID) -> Void = { _ in }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        ForEach(items, id: \.id) { item in
          TabButton(
            label: item.label,
            selected: item.id == selection
          ) {
            selection = item.id
            onSelect(item.id)
          }
          .padding(.trailing, 20)
        }
      }
      .padding(.top, 8)
      .padding(.bottom, 10)

      Rectangle()
        .fill(Theme.separator)
        .frame(height: 1)
    }
    .accessibilityElement(children: .contain)
  }

  private struct TabButton: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        Text(label)
          .font(Theme.body(selected ? .bold : .semibold))
          .foregroundStyle(selected ? Theme.text : Theme.text2)
          .overlay(alignment: .bottom) {
            if selected {
              Capsule()
                .fill(Theme.accent)
                .frame(height: 2.5)
                .offset(y: 7.5)
            }
          }
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("切换到\(label)")
      .accessibilityLabel(label)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
  }
}

enum SideItem: Hashable {
  case home, search, songlists, nowPlaying, history, downloads, source
  case playlist(String)
  case board(String)
  case songlistDetail(ALSongListItem, source: String)
}

struct CoverThumb: View {
  var url: String?
  var size: CGFloat = 40
  var cornerRadius: CGFloat = 6

  var body: some View {
    Group {
      if let u = url, let link = URL(string: u) {
        AsyncImage(url: link) { phase in
          switch phase {
          case .success(let img):
            img.resizable().aspectRatio(contentMode: .fill)
          case .failure:
            fallback
          case .empty:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
              .fill(Theme.cardHover)
          @unknown default:
            fallback
          }
        }
      } else {
        fallback
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
  }

  private var fallback: some View {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      .fill(Theme.cardHover)
      .overlay(Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(Theme.text2))
  }
}

struct SuggestionsDropdown: View {
  var items: [String]
  var action: (String) -> Void
  @State private var hovered: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(items.prefix(8), id: \.self) { word in
        Button {
          action(word)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
              .font(Theme.caption())
              .foregroundStyle(Theme.text2)
            Text(word)
              .font(Theme.body())
              .lineLimit(1)
              .foregroundStyle(hovered == word ? Theme.text : Theme.text2)
            Spacer()
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in hovered = h ? word : (hovered == word ? nil : hovered) }
        .accessibilityLabel("搜索建议：\(word)")

        if word != items.prefix(8).last {
          Rectangle().fill(Theme.separator).frame(height: 1)
            .padding(.leading, 32)
        }
      }
    }
    .padding(.vertical, 4)
    .background(
      RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        .fill(Theme.card)
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    )
  }
}

// MARK: - 词条流式布局（热门搜索词等 chip 列表；自适应网格近似流式）
struct FlowChips: View {
  var items: [String]
  var action: (String) -> Void
  @State private var hovered: String?

  var body: some View {
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 88, maximum: 180), spacing: 10)],
      alignment: .leading,
      spacing: 10
    ) {
      ForEach(items, id: \.self) { word in
        Button {
          action(word)
        } label: {
          Text(word)
            .font(Theme.body())
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .foregroundStyle(hovered == word ? Theme.text : Theme.text2)
            .background(
              Capsule().fill(hovered == word ? Theme.navHover : Theme.card)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in hovered = h ? word : (hovered == word ? nil : hovered) }
        .accessibilityLabel("搜索\(word)")
      }
    }
  }
}

struct FlowLayout: Layout {
  var spacing: CGFloat = 0

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxWidth = proposal.width ?? .infinity
    var width: CGFloat = 0, height: CGFloat = 0
    var lineWidth: CGFloat = 0, lineHeight: CGFloat = 0
    for sub in subviews {
      let s = sub.sizeThatFits(.unspecified)
      if lineWidth > 0, lineWidth + spacing + s.width > maxWidth {
        height += lineHeight + spacing
        lineWidth = s.width
        lineHeight = s.height
      } else {
        lineWidth += (lineWidth == 0 ? 0 : spacing) + s.width
        lineHeight = max(lineHeight, s.height)
      }
      width = max(width, lineWidth)
    }
    height += lineHeight
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
    for sub in subviews {
      let s = sub.sizeThatFits(.unspecified)
      if x > bounds.minX, x + s.width > bounds.maxX {
        x = bounds.minX
        y += lineHeight + spacing
        lineHeight = 0
      }
      sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
      x += s.width + spacing
      lineHeight = max(lineHeight, s.height)
    }
  }
}

