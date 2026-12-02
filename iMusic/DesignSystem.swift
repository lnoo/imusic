import SwiftUI
import AppKit

// MARK: - Motion tokens and helpers for consistent, reduced-motion-aware animation
enum Motion {
    /// Quick press feedback
    static let pressDuration: Double = 0.1
    /// Hover/selection transitions
    static let hoverDuration: Double = 0.12
    /// Overlay show/hide (volume, popovers)
    static let overlayDuration: Double = 0.15
    /// Banner / top bar transitions
    static let bannerDuration: Double = 0.2
    /// Navigation/content transitions
    static let navDuration: Double = 0.2

    static func hover(_ reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: hoverDuration)
    }
    static func overlay(_ reduce: Bool) -> Animation? {
        reduce ? nil : .easeInOut(duration: overlayDuration)
    }
    static func press(_ reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: pressDuration)
    }
    static func banner(_ reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: bannerDuration)
    }
}

private struct AppFocusRingModifier: ViewModifier {
    @Environment(\.isFocused) private var isFocused
    var cornerRadius: CGFloat = Theme.radiusRow

    func body(content: Content) -> some View {
        content
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Theme.focusRing.opacity(0.85), lineWidth: 1.5)
                        .padding(-2)
                }
            }
    }
}

extension View {
    /// Apply a consistent focus ring for dark theme; replace global focusEffectDisabled where needed.
    func appFocusRing(_ isFocused: Bool) -> some View {
        overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .stroke(Theme.focusRing.opacity(0.85), lineWidth: 1.5)
                    .padding(-2)
            }
        }
    }

    /// Subtle focus ring that follows SwiftUI focus state.
    func appFocusRing(cornerRadius: CGFloat = Theme.radiusRow) -> some View {
        modifier(AppFocusRingModifier(cornerRadius: cornerRadius))
    }
}

/// 背景材质：尊重「减少透明度」系统设置——开启时用实色代替模糊材质。
enum SurfaceMaterial {
  /// 音量气泡这类悬浮小面板的背景。
  static var floatingPanel: some View {
    Group {
      if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        Capsule()
          .fill(Theme.cardHover) // 提高不透明度、去掉模糊，但保持与材质态一致的形状
      } else {
        Capsule()
          .fill(.regularMaterial)
      }
    }
  }
}

/// Icon button with hover/press feedback and minimum hit area.
struct AppIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: CGFloat = 28
    var hoverBackground: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .background {
                if hoverBackground {
                    RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                        .fill(configuration.isPressed ? Theme.rowHover : Color.clear)
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                        .stroke(Theme.focusRing.opacity(0.85), lineWidth: 1.5)
                        .padding(-2)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(isEnabled ? 1 : 0.35)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Subtle press feedback for plain buttons/cards.
struct AppPressFeedbackStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.985

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                        .stroke(Theme.focusRing.opacity(0.7), lineWidth: 1.5)
                        .padding(-2)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
