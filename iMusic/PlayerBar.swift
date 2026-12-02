import SwiftUI

// MARK: - 全宽底部播放条
struct PlayerBar: View {
  @Environment(PlayerStore.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(DownloadStore.self) private var downloads
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var sel: SideItem
  @State private var isDraggingSlider = false
  @State private var dragProgress: Double = 0
  @State private var seekTarget: Double?
  @State private var seekTargetClearTask: Task<Void, Never>?
  @State private var showVolume = false
  @State private var showComments = false
  @State private var isHoveringVolume = false
  @State private var dismissVolumeTask: Task<Void, Never>?
  @State private var isHoverCover = false
  @State private var isHoverPlay = false

  private var currentSong: MusicInfo? { player.current }

  /// 次级行内容：加载/失败态展示 status（解析进展、失败原因），稳态显示歌手。
  /// status 的稳态文案（"正在播放 X"/"已暂停"）与播控按钮状态冗余，不展示。
  private var secondaryLine: (text: String, color: Color, help: String) {
    switch player.playbackState {
    case .failed:
      return (player.status, Theme.warning, player.status)
    case .loading:
      return (player.status, Theme.text2, player.status)
    case .idle, .ready:
      let singer = player.current?.singer ?? ""
      return (singer, Theme.text2, singer)
    }
  }

  private var displayedProgress: Double {
    if isDraggingSlider { return dragProgress }
    if let target = seekTarget { return target }
    return player.progress
  }

  private var displayedCurrentTime: Double {
    guard player.duration.isFinite, player.duration > 0 else { return 0 }
    return displayedProgress * player.duration
  }
  private var isLiked: Bool {
    guard let song = currentSong else { return false }
    return library.playlists.first(where: { $0.id == "fav" })?.songs.contains(where: { $0.id == song.id }) ?? false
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
    // 固定保留 1s 乐观显示：期间完全忽略 progress 回写，避免观察器旧值导致闪回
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

  private func toggleLike() {
    guard let song = currentSong else { return }
    if isLiked {
      library.remove(song, from: "fav")
    } else {
      library.add(song, to: "fav")
    }
  }

  private func download() {
    guard let song = currentSong else { return }
    Task {
      if let url = await player.resolveUrlOnly(song) {
        downloads.enqueue(song, urlString: url)
      }
    }
  }

  var body: some View {
    HStack(spacing: 16) {
      // 左：曲目信息
      HStack(spacing: 12) {
        Button {
          sel = .nowPlaying
        } label: {
          CoverThumb(url: player.current?.picUrl, size: 48, cornerRadius: Theme.radiusCover)
            .overlay(
              RoundedRectangle(cornerRadius: Theme.radiusCover, style: .continuous)
                .stroke(Color.white.opacity(isHoverCover ? 0.2 : 0), lineWidth: 1)
            )
        }
        .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.94))
        .appFocusRing(cornerRadius: Theme.radiusCover)
        .help("打开正在播放")
        .accessibilityLabel("打开正在播放")
        .onHover { isHoverCover = $0 }

        VStack(alignment: .leading, spacing: 3) {
          Text(player.current?.name ?? "未在播放")
            .font(Theme.body(.semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)

          // 次级行：加载/失败态展示 status 实时进展（解析中/换源中/失败原因），稳态显示歌手
          Text(secondaryLine.text)
            .font(Theme.caption())
            .foregroundStyle(secondaryLine.color)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(secondaryLine.help)
            .accessibilityLabel(secondaryLine.help)
        }
      }
      .frame(width: 240, alignment: .leading)

      Spacer(minLength: 8)

      // 中：播控 + 进度
      VStack(spacing: 6) {
        HStack(spacing: 18) {
          Button {
            player.cycleMode()
          } label: {
            Image(systemName: player.modeIcon)
              .font(Theme.body())
              .frame(width: 20, alignment: .center)
              .foregroundStyle(player.modeIcon == "repeat.1" ? Theme.accent : Theme.text2)
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
          .help("播放模式：\(player.mode.rawValue)")

          Button {
            player.prev()
          } label: {
            Image(systemName: "backward.fill")
              .font(.system(size: 14))
              .foregroundStyle(Theme.text2)
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
          .disabled(!player.canGoPrevious)
          .opacity(player.canGoPrevious ? 1 : 0.35)
          .help("上一首")
          .accessibilityLabel("上一首")

          Button {
            player.toggle()
          } label: {
            Image(systemName: {
              if case .failed = player.playbackState { return "arrow.clockwise" }
              return player.isPlaying ? "pause.fill" : "play.fill"
            }())
              .font(Theme.body(.bold))
              .foregroundStyle(Theme.textOnAccent)
              .frame(width: 32, height: 32)
              .background(Circle().fill(currentSong == nil ? Theme.cardHover : .white))
              .scaleEffect(isHoverPlay ? 1.06 : 1.0)
              .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85), value: isHoverPlay)
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.94))
          .disabled(!player.canTogglePlayback)
          .onHover { isHoverPlay = $0 }
          .help({
            if case .failed = player.playbackState { return "重试播放" }
            return player.isPlaying ? "暂停" : "播放"
          }())
          .accessibilityLabel({
            if case .failed = player.playbackState { return "重试播放" }
            return player.isPlaying ? "暂停" : "播放"
          }())

          Button {
            player.next()
          } label: {
            Image(systemName: "forward.fill")
              .font(.system(size: 14))
              .foregroundStyle(Theme.text2)
          }
          .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
          .disabled(!player.canGoNext)
          .opacity(player.canGoNext ? 1 : 0.35)
          .help("下一首")
          .accessibilityLabel("下一首")
        }

        HStack(spacing: 8) {
          Text(formatTime(displayedCurrentTime))
            .font(Theme.monoCaption())
            .foregroundStyle(Theme.text2)
            .frame(width: 36, alignment: .trailing)
            .accessibilityHidden(true)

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
            .tint(Theme.accent)
            .disabled(!player.canSeek)
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(formatTime(displayedCurrentTime))，总时长 \(formatTime(player.duration))")

          Text(formatTime(player.duration))
            .font(Theme.monoCaption())
            .foregroundStyle(Theme.text2)
            .frame(width: 36, alignment: .leading)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: 480)
      }
      .frame(maxWidth: 560)

      Spacer(minLength: 8)

      // 右：喜欢 / 下载 / 音量（滑条浮动，不占文档流）
      HStack(spacing: 12) {
        Button(action: toggleLike) {
          Image(systemName: isLiked ? "heart.fill" : "heart")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isLiked ? Theme.accent : Theme.text2)
            .symbolEffect(.bounce, value: isLiked)
        }
        .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
        .help(isLiked ? "从我喜欢中移除" : "加入我喜欢")
        .disabled(currentSong == nil)
        .opacity(currentSong == nil ? 0.35 : 1)

        Button(action: download) {
          Image(systemName: "arrow.down.circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.text2)
        }
        .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
        .help("下载")
        .disabled(currentSong == nil)
        .opacity(currentSong == nil ? 0.35 : 1)

        Button { showComments = true } label: {
          Image(systemName: "bubble.right")
            .font(.system(size: 14))
            .foregroundStyle(Theme.text2)
        }
        .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
        .help("评论")
        .disabled(currentSong == nil)
        .sheet(isPresented: $showComments) {
          if let song = currentSong {
            CommentSheet(music: song)
              .frame(minWidth: 520, minHeight: 520)
          }
        }

        Button {
          withAnimation(Motion.overlay(reduceMotion)) { showVolume.toggle() }
        } label: {
            Image(systemName: player.volume == 0 ? "speaker.slash.fill" : player.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
              .font(Theme.body())
              .frame(width: 20, alignment: .center)
              .foregroundStyle(showVolume ? .white : Theme.text2)
        }
        .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.92))
        .help("音量")
        .onHover { hovering in
          if hovering {
            dismissVolumeTask?.cancel()
            isHoveringVolume = true
          } else {
            isHoveringVolume = false
            scheduleVolumeDismiss()
          }
        }
        .overlay(alignment: .trailing) {
          if showVolume {
            Slider(
              value: Binding(
                get: { player.volume },
                set: { player.setVolume($0) }
              ),
              in: 0...1
            )
            .controlSize(.mini)
            .tint(.white)
            .frame(width: 90)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
              SurfaceMaterial.floatingPanel
                .overlay(
                  Capsule()
                    .stroke(Theme.separator, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            )
            .fixedSize()
            .offset(x: -30, y: 0)
            .onHover { hovering in
              if hovering {
                dismissVolumeTask?.cancel()
                isHoveringVolume = true
              } else {
                isHoveringVolume = false
                scheduleVolumeDismiss()
              }
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
          }
        }
        .zIndex(2)
      }
      .frame(alignment: .trailing)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .frame(height: 84)
    .frame(maxWidth: .infinity)
    .background(
      Rectangle()
        .fill(Theme.card)
        .overlay(alignment: .top) {
          Rectangle()
            .fill(Theme.separator)
            .frame(height: 1)
        }
    )
    .zIndex(1)
    .onChange(of: player.current?.id) { _, _ in
      resetSlider()
    }
    .onDisappear {
      isDraggingSlider = false
      seekTargetClearTask?.cancel()
    }
  }

  private func scheduleVolumeDismiss() {
    dismissVolumeTask?.cancel()
    dismissVolumeTask = Task {
      try? await Task.sleep(nanoseconds: 180_000_000)
      guard !Task.isCancelled, !isHoveringVolume else { return }
      withAnimation(Motion.hover(reduceMotion)) {
        showVolume = false
      }
    }
  }
}

