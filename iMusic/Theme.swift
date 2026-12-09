import AppKit
import SwiftUI

// MARK: - 双外观设计系统（系统语义色 + 系统强调色 + 语义字体）
// 底色/文字/状态色全部取系统语义色（windowBackground/label/controlBackground 等），
// 强调色跟随系统 accent（controlAccentColor）：accent 作填充，accentText 为文字版
// （浅色下与黑混合加深保对比），textOnAccent 按强调色亮度在黑/白间切换。
// 悬停色由系统底色按外观混白/混黑派生。动态色按窗口有效外观自动解析，调用方无感。

enum Theme {
  // MARK: 颜色（系统语义色 + 系统强调色派生）
  private static func isDarkAppearance(_ appearance: NSAppearance) -> Bool {
    let names: [NSAppearance.Name] = [.darkAqua, .aqua]
    return appearance.bestMatch(from: names) == NSAppearance.Name.darkAqua
  }

  /// 在指定外观下把 AppKit 系统色解析为 sRGB 具体色（经 performAsCurrentDrawingAppearance
  /// + CGColor 转换；AppKit 无 resolvedColor(with:)）
  private static func resolvedSystem(_ color: NSColor, appearance: NSAppearance) -> NSColor {
    var result = color
    appearance.performAsCurrentDrawingAppearance {
      if let rgb = color.cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
         let c = NSColor(cgColor: rgb) {
        result = c
      }
    }
    return result
  }

  /// 系统底色的悬停变体：暗外观与白混合、浅外观与黑混合（系统无现成 hover 语义色时派生）
  private static func hoverVariant(_ base: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
      let r = Theme.resolvedSystem(base, appearance: appearance)
      let dark = Theme.isDarkAppearance(appearance)
      return (dark ? r.blended(withFraction: 0.06, of: .white) : r.blended(withFraction: 0.04, of: .black)) ?? r
    }))
  }

  /// 系统强调色派生：以 controlAccentColor 为基底按外观变换（跟随系统设置实时变化）
  private static func systemAccent(_ transform: @escaping (NSColor, Bool) -> NSColor) -> Color {
    Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
      transform(Theme.resolvedAccent(appearance), Theme.isDarkAppearance(appearance))
    }))
  }

  private static func resolvedAccent(_ appearance: NSAppearance) -> NSColor {
    resolvedSystem(.controlAccentColor, appearance: appearance)
  }

  static let bg = Color(nsColor: .windowBackgroundColor)      // 内容区背景（系统）
  static let sidebar = Color(nsColor: .windowBackgroundColor) // 侧栏背景（系统；侧栏玻璃由系统分栏提供）
  static let card = Color(nsColor: .controlBackgroundColor)   // 卡片 / 播放条（系统控件底色）
  static let cardHover = hoverVariant(.controlBackgroundColor) // 卡片悬浮 / 描边（系统底色悬停派生）
  static let navHover = cardHover                              // 导航行悬浮（同卡片悬停）
  static let accent = Color(nsColor: .controlAccentColor)      // 系统强调色（填充）
  static let accentHover = systemAccent { base, dark in
    (dark ? base.blended(withFraction: 0.12, of: .white) : base.blended(withFraction: 0.10, of: .black)) ?? base
  }
  static let accentText = systemAccent { base, dark in
    dark ? base : (base.blended(withFraction: 0.28, of: .black) ?? base)
  }
  static let text = Color(nsColor: .labelColor)                // 主文字（系统）
  static let text2 = Color(nsColor: .secondaryLabelColor)      // 次级文字（系统）
  static let field = Color(nsColor: .textBackgroundColor)      // 文本域底（系统）
  static let danger = Color(nsColor: .systemRed)               // 危险操作（删除/错误）
  static let warning = Color(nsColor: .systemOrange)           // 警告/提示（版本过低、需更新）

  static let rowHover = cardHover
  static let separator = Color(nsColor: .separatorColor) // 系统分隔色（自动适配明暗/增强对比）
  static let scrollbar: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
    Theme.isDarkAppearance(appearance)
      ? NSColor(white: 1, alpha: 0.28)
      : NSColor(white: 0, alpha: 0.18)
  })

  // MARK: 圆角（Apple 式大圆角：卡片 14 / 行 10 / 封面 10，嵌套时近似同心）
  static let radiusCard: CGFloat = 14
  static let radiusRow: CGFloat = 10
  static let radiusCover: CGFloat = 10

  // MARK: 间距
  static let spaceXS: CGFloat = 8
  static let spaceSM: CGFloat = 12
  static let spaceMD: CGFloat = 16
  static let spaceLG: CGFloat = 24

  // MARK: 字阶（语义字体样式：跟随系统 Dynamic Type 与字重偏好，macOS 档位近似旧字号）
  static func caption(_ weight: Font.Weight = .medium) -> Font {
    .system(.subheadline, weight: weight)
  }
  static func body(_ weight: Font.Weight = .medium) -> Font {
    .system(.body, weight: weight)
  }
  static func bodySM(_ weight: Font.Weight = .regular) -> Font {
    .system(.callout, weight: weight)
  }
  static func title(_ weight: Font.Weight = .bold) -> Font {
    .system(.title3, weight: weight)
  }
  static func titleLG(_ weight: Font.Weight = .bold) -> Font {
    .system(.title, weight: weight)
  }
  static func display(_ weight: Font.Weight = .bold) -> Font {
    .system(.largeTitle, weight: weight)
  }
  static func monoCaption(_ weight: Font.Weight = .medium) -> Font {
    .system(.caption2, design: .monospaced, weight: weight)
  }

  /// 按字号分级的字距（Apple：大字号收紧、正文近零）
  static func tracking(for fontSize: CGFloat) -> CGFloat {
    switch fontSize {
    case 28...: return -0.02
    case 20..<28: return -0.01
    case 13..<20: return -0.005
    default: return 0
    }
  }

  // MARK: 通用组件样式
  /// 绿色圆形播放键（Spotify 灵魂组件）
  static func playButtonBG(enabled: Bool, hovered: Bool = false) -> some View {
    Circle().fill(!enabled ? cardHover : (hovered ? accentHover : text))
  }
  /// 次按钮描边（Spotify 灰边按钮）
  static func secondaryStroke() -> some View {
    RoundedRectangle(cornerRadius: radiusRow, style: .continuous)
      .stroke(separator, lineWidth: 1)
  }

  // MARK: 语义状态
  /// 强调色上的文字色：按系统强调色亮度在黑/白间切换（如黄强调色配黑字、蓝强调色配白字）
  static let textOnAccent: Color = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
    let c = Theme.resolvedAccent(appearance)
    func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    let lum = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    return lum > 0.25 ? NSColor.black : NSColor.white
  }))
}

extension Color {
  init(hex: UInt32) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: 1
    )
  }
}
