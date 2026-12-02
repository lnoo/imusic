import SwiftUI

// MARK: - 正在播放
struct NowPlayingView: View {
  @Environment(PlayerStore.self) private var player
  @Environment(SearchService.self) private var search
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var sel: SideItem
  @State private var singerHovered = false
  @State private var albumHovered = false

  /// 封面复制/下载的默认文件名（「歌手 - 歌名」；清洗在 CoverImageActions 内做）
  private var coverSuggestedName: String {
    let c = player.current
    let parts = [c?.singer, c?.name].compactMap { $0 }.filter { !$0.isEmpty }
    return parts.isEmpty ? "封面" : parts.joined(separator: " - ")
  }

  var body: some View {
    HStack(spacing: 28) {
      // 左侧：专辑艺术
      VStack(alignment: .leading, spacing: 18) {
        CoverBig(url: player.current?.picUrl, suggestedName: coverSuggestedName)

        VStack(alignment: .leading, spacing: 6) {
          Text(player.current?.name ?? "")
            .font(Theme.titleLG(.bold))
            .tracking(Theme.tracking(for: 24))
            .foregroundStyle(Theme.text)
            .lineLimit(2)

          // 点歌手 → 切到搜索页并搜该歌手（搜索框关键词同步更新）
          // 用 Button 而非 onTapGesture：pointer-down 立即给按压反馈，可取消、有焦点环。
          if let singer = player.current?.singer, !singer.isEmpty {
            Button {
              search.keyword = singer
              sel = .search
              Task { await search.searchAll(keyword: singer) }
            } label: {
              Text(singer)
                .font(Theme.title(.medium))
                .foregroundStyle(singerHovered ? Theme.text : Theme.text2)
                .underline(singerHovered)
                .lineLimit(1)
            }
            .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.97))
            .onHover { singerHovered = $0 }
            .help("搜索该歌手")
          }

          // 点专辑 → 切到搜索页并搜该专辑（与歌手同款交互；搜索框关键词同步更新）
          if let album = player.current?.albumName, !album.isEmpty {
            Button {
              search.keyword = album
              sel = .search
              Task { await search.searchAll(keyword: album) }
            } label: {
              Text(album)
                .font(Theme.body(.regular))
                .foregroundStyle(albumHovered ? Theme.text2 : Theme.text2.opacity(0.7))
                .underline(albumHovered)
                .lineLimit(1)
            }
            .buttonStyle(AppPressFeedbackStyle(pressedScale: 0.97))
            .onHover { albumHovered = $0 }
            .help("搜索该专辑")
          }
        }

        Spacer()
      }
      .padding(.top, 24)
      .padding(.leading, 28)
      .frame(width: 320)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: player.current?.id)

      // 右侧：歌词
      LyricView()
        .padding(.trailing, 20)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.bg)
  }
}

struct CoverBig: View {
  var url: String?
  /// 复制/下载的默认文件名（不含扩展名，扩展名按图片真实格式补）
  var suggestedName: String = "封面"
  @State private var isHovered = false

  var body: some View {
    Group {
      if let u = url, let link = URL(string: u) {
        AsyncImage(url: link) { phase in
          switch phase {
          case .success(let img):
            img.resizable().aspectRatio(contentMode: .fill)
          default:
            fallback
          }
        }
      } else {
        fallback
      }
    }
    .frame(width: 260, height: 260)
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    // 封面动作浮层：hover 显形「复制 / 下载」（有封面才挂）
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay(alignment: .topTrailing) {
      if url != nil {
        CoverActionsOverlay(urlString: url, suggestedName: suggestedName, isHovered: isHovered)
          .padding(10)
      }
    }
    .onHover { isHovered = $0 }
  }

  private var fallback: some View {
    RoundedRectangle(cornerRadius: 8, style: .continuous)
      .fill(Theme.cardHover)
      .overlay(
        Image(systemName: "music.note")
          .font(.system(size: 64))
          .foregroundStyle(Theme.text2)
      )
  }
}

// MARK: - 歌词视图 (流体遮罩 + 弹性同步滚动；有 lxlyric 时当前行逐字点亮；非中文歌词带源翻译)
struct LyricView: View {
  @Environment(PlayerStore.self) private var player
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  /// 系统机翻兜底单例（观察其状态以自动刷新歌词/开关）
  private let translator = LyricTranslator.shared

  /// 解析后的原文行（有 lxlyric 走逐字，否则走普通 LRC）
  private var baseLines: [LyricLine] {
    guard let info = player.lyric else { return [] }
    if let lx = info.lxlyric, !lx.isEmpty {
      let wordLines = LrcParser.parseWordSync(lx)
      if !wordLines.isEmpty { return wordLines }
    }
    return LrcParser.parse(info.lyric)
  }

  private var lines: [LyricLine] {
    let base = baseLines
    guard showTrans else { return base }
    // 非中文歌词 + 翻译开关 → 优先源自带 tlyric，否则用系统机翻（any-listen line-player 同款时间戳对齐）
    if hasSourceTlyric, let t = player.lyric?.tlyric, !t.isEmpty {
      return LrcParser.mergeTranslation(base, t)
    }
    if let machine = translator.currentCached, !machine.isEmpty {
      return LrcParser.mergeTranslation(base, machine)
    }
    return base
  }
  private var idx: Int? { LrcParser.index(at: player.currentTime, in: lines) }

  /// 源是否自带翻译（wy/tx/kw/mg 的 tlyric；kg 无）
  private var hasSourceTlyric: Bool {
    let t = player.lyric?.tlyric ?? ""
    return !t.isEmpty
  }
  /// 原文是否中文歌词（中文歌显示翻译没有意义）
  private var isChineseOriginal: Bool {
    guard let info = player.lyric else { return true }
    return LrcParser.isChinese([info.lxlyric, info.lyric].compactMap { $0 }.joined())
  }
  /// 翻译当前是否生效（开关开 + 非中文 + 有来源翻译或机翻已可用）
  private var showTrans: Bool {
    player.showTranslation && !isChineseOriginal && (hasSourceTlyric || translator.available)
  }
  /// 翻译是否可能（非中文 + 有源翻译或机翻可用）——用于开关按钮显隐
  private var translationPossible: Bool {
    !isChineseOriginal && (hasSourceTlyric || translator.available)
  }

  var body: some View {
    let parsedLines = lines
    let currentIdx = idx

    ScrollViewReader { proxy in
      ScrollView(showsIndicators: false) {
        LazyVStack(alignment: .leading, spacing: 14) {
          if parsedLines.isEmpty {
            Text(player.lyric?.lyric ?? "暂无歌词")
              .font(Theme.title(.medium))
              .foregroundStyle(Theme.text2)
              .padding(.vertical, 60)
              .textSelection(.enabled)
          } else {
            Color.clear.frame(height: 120) // 顶部留白

            ForEach(parsedLines.indices, id: \.self) { i in
              let isCurrent = (i == currentIdx)
              lyricLine(parsedLines[i], isCurrent: isCurrent)
                .id(i)
                .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: currentIdx)
                .onTapGesture {
                  player.seek(parsedLines[i].time / max(player.duration, 1.0))
                }
            }

            Color.clear.frame(height: 160) // 底部留白
          }
        }
        .padding(.horizontal, 24)
      }
      .mask {
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.12),
            .init(color: .black, location: 0.88),
            .init(color: .clear, location: 1.0)
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      }
      .overlay(alignment: .topTrailing) {
        if translationPossible {
          translationToggle
            .padding(.top, 8)
            .padding(.trailing, 4)
        }
      }
      .onChange(of: currentIdx) { _, newIdx in
        guard let newIdx, !reduceMotion else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
          proxy.scrollTo(newIdx, anchor: .center)
        }
      }
      // 歌词/歌曲变化 → 无源翻译且非中文时触发系统机翻（幂等，完成后自动刷新）
      .task(id: player.current?.id ?? "") {
        let songID = player.current?.id ?? ""
        guard !songID.isEmpty else { return }
        await translator.ensureTranslation(songID: songID, base: baseLines, hasSourceTlyric: hasSourceTlyric)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// 翻译开关（仅翻译可能时出现；状态持久化 lyric.showTranslation；机翻进行中显示进度）
  private var translationToggle: some View {
    Button {
      player.showTranslation.toggle()
    } label: {
      Group {
        if translator.isTranslating && !hasSourceTlyric {
          ProgressView()
            .controlSize(.mini)
        } else {
          Image(systemName: "translate")
            .font(Theme.caption(.semibold))
        }
      }
      .foregroundStyle(player.showTranslation ? Theme.accent : Theme.text2.opacity(0.45))
      .frame(width: 24, height: 24)
      .background(Circle().fill(Theme.card.opacity(0.9)))
    }
    .buttonStyle(.plain)
    .help(player.showTranslation ? "隐藏中文翻译" : "显示中文翻译")
    .accessibilityLabel(player.showTranslation ? "隐藏中文翻译" : "显示中文翻译")
  }

  /// 行渲染：当前行且有词段 → 逐字点亮（已唱全亮、未唱半透明）；其余行纯文本；翻译小字随行。
  /// 当前行逐字用 FlowLayout（超长行自动换行，避免 HStack 挤压/截断）
  @ViewBuilder private func lyricLine(_ line: LyricLine, isCurrent: Bool) -> some View {
    if isCurrent, let words = line.words, !words.isEmpty {
      VStack(alignment: .leading, spacing: 5) {
        FlowLayout(spacing: 0) {
          let lineStart = line.time
          ForEach(Array(words.enumerated()), id: \.offset) { _, word in
            let wordTime = lineStart + word.start
            let sung = player.currentTime >= wordTime
            Text(word.text)
              .font(.system(size: 24, weight: .bold))
              .foregroundStyle(sung ? Color.white : Color.white.opacity(0.42))
              .onTapGesture {
                player.seek(wordTime / max(player.duration, 1.0))
              }
          }
        }
        if let trans = line.translation, !trans.isEmpty {
          Text(trans)
            .font(Theme.body(.semibold))
            .foregroundStyle(Color.white.opacity(0.7))
        }
      }
      .scaleEffect(1.03, anchor: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(line.translation.map { "\(line.text)，\($0)" } ?? line.text)
    } else {
      VStack(alignment: .leading, spacing: 4) {
        Text(line.text)
          .font(isCurrent ? .system(size: 24, weight: .bold) : .system(size: 16, weight: .medium))
          .foregroundStyle(isCurrent ? Color.white : Theme.text2.opacity(0.55))
        if let trans = line.translation, !trans.isEmpty {
          Text(trans)
            .font(isCurrent ? .system(size: 14, weight: .semibold) : .system(size: 13, weight: .medium))
            .foregroundStyle(isCurrent ? Color.white.opacity(0.7) : Theme.text2.opacity(0.38))
        }
      }
      .scaleEffect(isCurrent ? 1.03 : 1.0, anchor: .leading)
    }
  }
}

