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
///
/// 只在这个控件「获得焦点的那一刻」按需关掉它自己的焦点环（O(1)）：文本编辑期间
/// `window.firstResponder` 是 field editor（NSTextView），其 `delegate` 即所属输入框，
/// 直接定位即可。不再在每次 firstResponder 变化时同步递归整窗视图树——那笔全树遍历
/// 压在焦点切换事件上，首次聚焦工具栏搜索框时与文本输入栈初始化叠加在同一次主线程
/// 突发里，会挤掉 CoreAudio 的一轮 I/O 周期（正在播放的歌曲听到一声短暂杂音）。
/// 键盘焦点不再有可见指示为产品取舍，VoiceOver 的系统光标不受影响。
@MainActor
private struct FocusRingSuppressor: NSViewRepresentable {
  func makeNSView(context: Context) -> SuppressorView {
    let view = SuppressorView()
    view.attach()
    return view
  }

  func updateNSView(_ nsView: SuppressorView, context: Context) {
    nsView.attach()
  }

  final class SuppressorView: NSView {
    // 仅在主线程（viewDidMoveToWindow/deinit 清理）读写，nonisolated(unsafe) 供 deinit 访问
    nonisolated(unsafe) private var firstResponderObservation: NSKeyValueObservation?
    nonisolated(unsafe) private var keyNotificationObserver: NSObjectProtocol?

    /// 纯观察者：永不参与命中测试，不挡上层点击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      attach()
    }

    deinit {
      firstResponderObservation?.invalidate()
      if let keyNotificationObserver {
        NotificationCenter.default.removeObserver(keyNotificationObserver)
      }
    }

    /// 幂等绑定当前窗口：工具栏搜索框在点击展开时才创建新实例、且不触发 SwiftUI 更新，
    /// 故靠 firstResponder 变化捕获「新实例获得焦点」的瞬间；becomeKey 兜住初始焦点。
    func attach() {
      firstResponderObservation?.invalidate()
      firstResponderObservation = nil
      if let keyNotificationObserver {
        NotificationCenter.default.removeObserver(keyNotificationObserver)
        self.keyNotificationObserver = nil
      }
      guard let window else { return }
      // firstResponder 只在主线程变化、通知也投递到主队列，回调内可安全假定主线程隔离
      firstResponderObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
        MainActor.assumeIsolated { self?.style(window.firstResponder) }
      }
      keyNotificationObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
      ) { [weak self, weak window] _ in
        MainActor.assumeIsolated { self?.style(window?.firstResponder) }
      }
      style(window.firstResponder)
    }

    /// 只处理获得焦点的那个控件；控件可能在 becomeFirstResponder 之后自行重建 cell，
    /// 下帧再压一次（仍是 O(1)，且不占用焦点事件本身的时间）。
    private func style(_ responder: NSResponder?) {
      guard let control = Self.control(for: responder) else { return }
      Self.removeFocusRing(control)
      DispatchQueue.main.async { [weak control] in
        MainActor.assumeIsolated {
          guard let control else { return }
          Self.removeFocusRing(control)
        }
      }
    }

    /// field editor（NSTextView）的 delegate 就是所属输入框；非文本控件直接命中自身
    private static func control(for responder: NSResponder?) -> NSControl? {
      if let control = responder as? NSControl { return control }
      if let editor = responder as? NSTextView { return editor.delegate as? NSControl }
      return nil
    }

    private static func removeFocusRing(_ control: NSControl) {
      if control.focusRingType != .none { control.focusRingType = .none }
    }
  }
}

// MARK: - 文本输入栈预热

/// macOS 的 field editor / NSTextInputContext / 输入法会话都在「本进程第一次进入文本编辑」
/// 时才建立。这次一次性初始化会 burst 在主线程上，使进程内的 CoreAudio HAL I/O 线程错过一轮
/// 周期（日志：HALC_ProxyIOContext::IOWorkLoop: skipping cycle due to overload），
/// 听感就是第一次点搜索框时正在播放的歌曲出现一声短暂杂音，之后再聚焦不再复现。
///
/// 标准做法是把这笔一次性成本挪到启动后、播放前的静默期：让一个不可见的 NSTextField
/// 先成为一次 first responder，把 field editor、输入上下文与输入法连接都建好，随后立即归还。
/// 注意不能 `isHidden = true`（隐藏视图无法成为第一响应者），用零 alpha + 屏外坐标。
@MainActor
private enum TextInputWarmup {
  private static var hasWarmed = false

  static func run(in host: NSView, window: NSWindow) {
    guard !hasWarmed else { return }
    hasWarmed = true
    let probe = NSTextField(frame: NSRect(x: -10_000, y: -10_000, width: 1, height: 1))
    probe.isEditable = true
    probe.isSelectable = true
    probe.isBordered = false
    probe.drawsBackground = false
    probe.focusRingType = .none
    probe.alphaValue = 0
    // 挂到 NSViewRepresentable 自己的宿主视图下，不直接写入 SwiftUI 管理的 NSHostingController.view
    host.addSubview(probe)
    let previous = window.firstResponder
    _ = window.makeFirstResponder(probe)
    if let previous { _ = window.makeFirstResponder(previous) }
    // 回迁失败时移除即让窗口收回焦点，不残留一个隐形 first responder
    probe.removeFromSuperview()
  }
}

@MainActor
private struct TextInputWarmupBridge: NSViewRepresentable {
  func makeNSView(context: Context) -> BridgeView { BridgeView() }
  func updateNSView(_ nsView: BridgeView, context: Context) {}

  final class BridgeView: NSView {
    private var scheduled = false

    /// 纯观察者：永不参与命中测试，不挡上层点击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil, !scheduled else { return }
      scheduled = true
      // 让窗口先完成首帧，别和启动期绘制抢同一轮主线程
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self, let window = self.window else { return }
          TextInputWarmup.run(in: self, window: window)
        }
      }
    }
  }
}

extension View {
  /// 去掉本窗口内 AppKit 控件（搜索框/TextField/SecureField 等）focus 时的系统边框；
  /// 挂在根视图上覆盖工具栏搜索框，挂在单个输入框上覆盖其所在窗口（含设置场景）。
  func suppressFocusRing() -> some View {
    background(FocusRingSuppressor())
  }

  /// 一次性预热文本输入栈（进程内只生效一次）：避免首次聚焦输入框时挤掉音频 I/O 周期。
  /// 挂在主窗口根视图上；设置窗口等后续场景复用已建好的输入栈，无需重复预热。
  func warmUpTextInput() -> some View {
    background(TextInputWarmupBridge())
  }
}

// MARK: - 窗口外观同步桥

/// `.preferredColorScheme` 只改 SwiftUI 子树环境色，改不动 AppKit 窗口材质
/// （Settings 窗标题栏/Form 背景等仍跟系统外观）。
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
  /// 让所在窗口的 AppKit 外观与应用外观设置同步（挂场景根：主窗口/设置窗口）。
  func windowAppearance(_ mode: AppearanceMode) -> some View {
    background(WindowAppearanceBridge(appearance: mode.nsAppearance))
  }

}
