import SwiftUI
import AppKit

// MARK: - 顶部菜单栏（MenuBarExtra）
// 图标态：无曲目=音符；播放中=暂停符；已暂停=播放符；失败=实心感叹号
// 加载中=沙漏：延迟 200ms 才显示（快源不闪现），显示期间脉冲呼吸；闸门未开时保持进入 loading 前的字形
// 图标切换统一走 .contentTransition(.symbolEffect(.replace)) 形变，尊重「减少动态效果」
// 点击展开：曲目信息 + 上一首/暂停/下一首 + 进度 + 打开主界面/退出

struct MenuBarLabel: View {
  @Environment(PlayerStore.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// loading 字形延迟显示：快源下 loading 只持续几十毫秒，直接切沙漏会「音符→沙漏→暂停」三连闪
  @State private var loadingGlyphVisible = false
  /// 进入 loading 前的字形：闸门未开期间维持原样，避免「播放→(闪一帧播放)→暂停」的二次跳变
  @State private var heldGlyph: String?
  @State private var loadingGateTask: Task<Void, Never>?

  var body: some View {
    Image(systemName: glyphName)
      .symbolRenderingMode(.hierarchical)
      .symbolEffect(.pulse, options: .repeating, isActive: loadingGlyphVisible && !reduceMotion)
      .contentTransition(.symbolEffect(.replace))
      .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: glyphName)
      .onAppear {
        if heldGlyph == nil { heldGlyph = settledGlyph }
      }
      .onChange(of: player.playbackState) { _, newState in
        syncLoadingGate(newState)
      }
      .onChange(of: settledGlyph) { _, newValue in
        if let newValue { heldGlyph = newValue }
      }
      .onDisappear {
        loadingGateTask?.cancel()
        loadingGlyphVisible = false
      }
      .accessibilityLabel(accessibilityLabel)
  }

  /// 非 loading 态的稳定字形；loading 时返回 nil（延迟期内沿用 heldGlyph）
  private var settledGlyph: String? {
    guard player.current != nil else { return "music.note" }
    switch player.playbackState {
    case .idle:
      return "play.fill"
    case .loading:
      return nil
    case .ready:
      return player.isPlaying ? "pause.fill" : "play.fill"
    case .failed:
      return "exclamationmark.circle.fill"
    }
  }

  private var glyphName: String {
    if loadingGlyphVisible { return "hourglass" }
    if let settled = settledGlyph { return settled }
    if let heldGlyph { return heldGlyph }
    return player.isPlaying ? "pause.fill" : "play.fill"
  }

  /// loading 闸门：进入后 200ms 仍在加载才亮沙漏，离开立即熄灭。
  /// 防闪现只作用于字形，VoiceOver 仍按真实状态播报。
  private func syncLoadingGate(_ state: PlayerStore.PlaybackState) {
    loadingGateTask?.cancel()
    loadingGateTask = nil
    guard case .loading = state else {
      loadingGlyphVisible = false
      return
    }
    loadingGateTask = Task {
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled, case .loading = player.playbackState else { return }
      loadingGlyphVisible = true
    }
  }

  private var accessibilityLabel: String {
    guard let name = player.current?.name else { return "iMusic，未在播放" }
    switch player.playbackState {
    case .idle:
      return "iMusic，\(name)"
    case .loading:
      return "iMusic，正在加载 \(name)"
    case .ready:
      return "iMusic，\(player.isPlaying ? "正在播放" : "已暂停") \(name)"
    case .failed:
      return "iMusic，\(name) 播放失败"
    }
  }
}

struct MenuBarView: View {
  @Environment(AppState.self) private var state
  @Environment(PlayerStore.self) private var player
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isDraggingSlider = false
  @State private var dragProgress: Double = 0
  @State private var seekTarget: Double?
  @State private var seekTargetClearTask: Task<Void, Never>?

  private var displayedProgress: Double {
    if isDraggingSlider { return dragProgress }
    if let target = seekTarget { return target }
    return player.progress
  }

  private var displayedCurrentTime: Double {
    guard player.duration.isFinite, player.duration > 0 else { return 0 }
    return displayedProgress * player.duration
  }

  private var trackSubtitle: String {
    guard player.current != nil else { return "从主界面选择歌曲" }
    switch player.playbackState {
    case .loading, .failed:
      return player.status
    case .idle, .ready:
      return player.current?.singer ?? ""
    }
  }

  private func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let totalSeconds = Int(seconds)
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let remainingSeconds = totalSeconds % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
    }
    return String(format: "%02d:%02d", minutes, remainingSeconds)
  }

  private func commitSeek(_ value: Double) {
    let clamped = max(0, min(1, value))
    seekTarget = clamped
    player.seek(clamped)
    isDraggingSlider = false
    seekTargetClearTask?.cancel()
    seekTargetClearTask = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      await MainActor.run { seekTarget = nil }
    }
  }

  private func resetSlider() {
    isDraggingSlider = false
    seekTarget = nil
    seekTargetClearTask?.cancel()
    dragProgress = player.progress
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      trackHeader

      if player.canSeek {
        progressSection
      }

      controlRow

      Divider()
        .overlay(Theme.separator)

      footer
    }
    .padding(14)
    .frame(width: 300)
    // 背景交还系统 popover 玻璃层（不再自绘实色）
    .foregroundStyle(Theme.text)
    .preferredColorScheme(state.appearanceMode.colorScheme)
    .tint(Theme.accentText)
    .onChange(of: player.current?.id) { _, _ in
      resetSlider()
    }
    .onDisappear {
      isDraggingSlider = false
      seekTargetClearTask?.cancel()
    }
  }

  private var trackHeader: some View {
    HStack(spacing: 10) {
      CoverThumb(url: player.current?.picUrl, size: 44, cornerRadius: 8)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(player.current?.name ?? "未在播放")
          .font(Theme.body(.semibold))
          .lineLimit(1)

        Text(trackSubtitle)
          .font(Theme.caption())
          .foregroundStyle(Theme.text2)
          .lineLimit(1)
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: 0)
    }
  }

  private var progressSection: some View {
    VStack(spacing: 4) {
      Slider(
        value: Binding(
          get: { displayedProgress },
          set: { value in
            dragProgress = value
            // 拖动期间进入 scrub；松手后的乐观区间（seekTarget 非空）忽略偶发 set
            if seekTarget == nil { isDraggingSlider = true }
          }
        ),
        in: 0...1,
        onEditingChanged: { isEditing in
          if isEditing {
            isDraggingSlider = true
          } else {
            commitSeek(dragProgress)
          }
        }
      )
      .controlSize(.mini)
      .accessibilityLabel("播放进度")
      .accessibilityValue("\(formatTime(displayedCurrentTime))，总时长 \(formatTime(player.duration))")

      HStack {
        Text(formatTime(displayedCurrentTime))
        Spacer()
        Text(formatTime(player.duration))
      }
      .font(Theme.monoCaption())
      .foregroundStyle(Theme.text2)
      .accessibilityHidden(true)
    }
  }

  private var controlRow: some View {
    HStack(spacing: 10) {
      Spacer()

      Button {
        player.prev()
      } label: {
        Image(systemName: "backward.fill")
          .frame(width: 28, height: 22)
      }
      .buttonStyle(.borderless)
      .disabled(!player.canGoPrevious)
      .help("上一首")
      .accessibilityLabel("上一首")

      Button {
        player.toggle()
      } label: {
        Image(systemName: playbackSymbolName)
          .font(Theme.body(.bold))
          .contentTransition(.symbolEffect(.replace))
          .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: playbackSymbolName)
          .frame(width: 36, height: 26)
      }
      .buttonStyle(.glassProminent)
      .controlSize(.small)
      .disabled(!player.canTogglePlayback)
      .help(playbackHelp)
      .accessibilityLabel(playbackHelp)

      Button {
        player.next()
      } label: {
        Image(systemName: "forward.fill")
          .frame(width: 28, height: 22)
      }
      .buttonStyle(.borderless)
      .disabled(!player.canGoNext)
      .help("下一首")
      .accessibilityLabel("下一首")

      Spacer()
    }
    .frame(maxWidth: .infinity)
  }

  private var playbackSymbolName: String {
    if case .failed = player.playbackState { return "arrow.clockwise" }
    return player.isPlaying ? "pause.fill" : "play.fill"
  }

  private var playbackHelp: String {
    if case .loading = player.playbackState { return "正在加载" }
    if case .failed = player.playbackState { return "重试播放" }
    return player.isPlaying ? "暂停" : "播放"
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Button {
        player.cycleMode()
      } label: {
        Label(player.mode.rawValue, systemImage: player.modeIcon)
          .font(Theme.caption())
      }
      .buttonStyle(.borderless)
      .help("播放模式：\(player.mode.rawValue)")
      .accessibilityLabel("播放模式，\(player.mode.rawValue)")

      Spacer()

      Button("主界面") {
        openMainWindow()
      }
      .buttonStyle(.borderless)
      .font(Theme.caption())

      Button {
        NSApplication.shared.terminate(nil)
      } label: {
        Image(systemName: "power")
          .font(Theme.caption())
      }
      .buttonStyle(.borderless)
      .help("退出 iMusic")
      .accessibilityLabel("退出 iMusic")
    }
  }

  private func openMainWindow() {
    NSApp.activate()
    openWindow(id: "main")
    dismiss()
  }
}
