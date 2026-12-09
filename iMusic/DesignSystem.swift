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

/// 背景材质：尊重「减少透明度」系统设置——开启时用实色代替模糊材质。
enum SurfaceMaterial {
  /// 音量气泡这类悬浮小面板的背景：Liquid Glass 胶囊（减少透明度时退回实色）。
  static var floatingPanel: some View {
    Group {
      if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        Capsule()
          .fill(Theme.cardHover) // 提高不透明度、去掉模糊，但保持与材质态一致的形状
      } else {
        Capsule()
          .fill(.clear)
          .glassEffect(.regular, in: Capsule())
      }
    }
  }
}

/// Icon button with hover/press feedback and minimum hit area.
struct AppIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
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
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(isEnabled ? 1 : 0.35)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Subtle press feedback for plain buttons/cards.
struct AppPressFeedbackStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.985

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - 抑制 AppKit 控件的焦点环

/// AppKit 输入框（NSTextField/NSSearchField/NSSecureTextField 等 NSControl 子类）的
/// focus ring 由 AppKit 自绘，SwiftUI 的 `.focusEffectDisabled()` 管不到（工具栏搜索框最典型）。
/// 本安装器挂在视图背景中，沿层级向上找到窗口根视图后递归，把所有 NSControl 的
/// `focusRingType` 设为 `.none`（公开 API）；只去掉 active 时的边框，静止边框/底色保留。
/// 工具栏搜索字段在展开编辑时才被创建，故另监听窗口 firstResponder 变化与 becomeKey，
/// 在新实例获得焦点的瞬间补设；键盘焦点不再有可见指示为产品取舍，
/// VoiceOver 的系统光标不受影响。
@MainActor
private struct FocusRingSuppressor: NSViewRepresentable {
  func makeNSView(context: Context) -> SuppressorView {
    let view = SuppressorView()
    view.suppress()
    return view
  }

  func updateNSView(_ nsView: SuppressorView, context: Context) {
    nsView.suppress()
  }

  final class SuppressorView: NSView {
    // 仅在主线程（viewDidMoveToWindow/deinit 清理）读写，nonisolated(unsafe) 供 deinit 访问
    nonisolated(unsafe) private var firstResponderObservation: NSKeyValueObservation?
    nonisolated(unsafe) private var keyNotificationObserver: NSObjectProtocol?

    /// 纯观察者：永不参与命中测试，不挡上层点击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      // 工具栏搜索框在点击展开时才创建新实例、且不触发 SwiftUI 更新，
      // 故常驻监听窗口 firstResponder 变化（获得焦点瞬间重设）与窗口变为 key 时机。
      firstResponderObservation?.invalidate()
      firstResponderObservation = nil
      if let keyNotificationObserver {
        NotificationCenter.default.removeObserver(keyNotificationObserver)
        self.keyNotificationObserver = nil
      }
      guard let window else { return }
      // firstResponder 只在主线程变化、通知也投递到主队列，回调内可安全假定主线程隔离
      firstResponderObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
        guard let self else { return }
        MainActor.assumeIsolated { self.suppress() }
      }
      keyNotificationObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
      ) { [weak self] _ in
        guard let self else { return }
        MainActor.assumeIsolated { self.suppress() }
      }
      suppress()
    }

    deinit {
      firstResponderObservation?.invalidate()
      if let keyNotificationObserver {
        NotificationCenter.default.removeObserver(keyNotificationObserver)
      }
    }

    func suppress() {
      _ = suppressNow()
      // 层级在本次更新之后才搭完（如工具栏搜索字段在布局阶段创建）时下帧再遍历一次
      DispatchQueue.main.async { [weak self] in _ = self?.suppressNow() }
    }

    @discardableResult
    private func suppressNow() -> Bool {
      var root: NSView? = self
      while let parent = root?.superview { root = parent }
      guard let root else { return false }
      Self.apply(to: root)
      return true
    }

    private static func apply(to view: NSView) {
      if let control = view as? NSControl, control.focusRingType != .none {
        control.focusRingType = .none
      }
      for subview in view.subviews { apply(to: subview) }
    }
  }
}

extension View {
  /// 去掉本窗口内 AppKit 控件（搜索框/TextField/SecureField 等）focus 时的系统边框；
  /// 挂在根视图上覆盖工具栏搜索框，挂在单个输入框上覆盖其所在窗口（含设置场景）。
  func suppressFocusRing() -> some View {
    background(FocusRingSuppressor())
  }
}

// MARK: - 窗口外观同步桥

/// `.preferredColorScheme` 只改 SwiftUI 子树环境色，改不动 AppKit 窗口材质
/// （MenuBarExtra 面板、Settings 窗标题栏/Form 背景等仍跟系统外观）。
/// 本桥挂在各场景根内容上，在视图进窗口与外观模式变化时把
/// `window.appearance` 设为应用设置对应值（跟随系统时设 nil 复位）。
/// 与各视图已有的 `.preferredColorScheme` 并存、保持一致。
@MainActor
private struct WindowAppearanceBridge: NSViewRepresentable {
  var appearance: NSAppearance?

  func makeNSView(context: Context) -> BridgeView {
    let view = BridgeView()
    view.desiredAppearance = appearance
    view.applyAppearance()
    return view
  }

  func updateNSView(_ nsView: BridgeView, context: Context) {
    nsView.desiredAppearance = appearance
    nsView.applyAppearance()
  }

  final class BridgeView: NSView {
    var desiredAppearance: NSAppearance?

    /// 纯观察者：永不参与命中测试，不挡上层点击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      applyAppearance()
    }

    func applyAppearance() {
      guard let window else { return }
      // NSAppearance 按 name 比较即可（ nil = 跟随系统，与窗口默认一致时不重复赋值）
      if window.appearance?.name != desiredAppearance?.name {
        window.appearance = desiredAppearance
      }
    }
  }
}

extension View {
  /// 让所在窗口的 AppKit 外观与应用外观设置同步（挂场景根：主窗口/菜单栏/设置窗口）。
  func windowAppearance(_ mode: AppearanceMode) -> some View {
    background(WindowAppearanceBridge(appearance: mode.nsAppearance))
  }
}
