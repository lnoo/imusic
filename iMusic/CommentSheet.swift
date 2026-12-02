import SwiftUI

// MARK: - 歌曲评论（对齐 online-metadata 五源 musicComment：hot / new 分页）

struct CommentSheet: View {
  let music: MusicInfo
  @Environment(\.dismiss) private var dismiss

  private enum Kind: String { case hot, new }
  @State private var kind: Kind = .hot
  @State private var page = 1
  @State private var items: [ALMusicCommentItem] = []
  @State private var total = 0
  @State private var loading = false
  @State private var error: String?

  private var hasMore: Bool { items.count < total }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("评论 · \(music.name)")
          .font(Theme.title())
          .foregroundStyle(Theme.text)
          .lineLimit(1)
        Spacer()
        Picker("类型", selection: $kind) {
          Text("热门").tag(Kind.hot)
          Text("最新").tag(Kind.new)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .tint(Theme.accent)
        .frame(width: 180)
        Button("关闭") { dismiss() }
          .buttonStyle(.plain)
          .foregroundStyle(Theme.text2)
      }

      if let e = error {
        Label(e, systemImage: "exclamationmark.triangle.fill")
          .font(Theme.caption())
          .foregroundStyle(Theme.danger)
      }

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(items, id: \.id) { item in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 6) {
                Text(item.userName.isEmpty ? "匿名" : item.userName)
                  .font(Theme.body(.semibold))
                  .foregroundStyle(Theme.text)
                if let t = item.time, t > 0 {
                  Text(Date(timeIntervalSince1970: TimeInterval(t) / 1000), style: .relative)
                    .font(Theme.caption())
                    .foregroundStyle(Theme.text2)
                }
                Spacer()
                if let n = item.likedCount { Text("♥ \(n)").font(Theme.caption()).foregroundStyle(Theme.text2) }
              }
              Text(item.text)
                .font(Theme.bodySM())
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
              if let replies = item.reply, !replies.isEmpty {
                ForEach(replies, id: \.id) { r in
                  Text("  ↳ \(r.userName)：\(r.text)")
                    .font(Theme.caption())
                    .foregroundStyle(Theme.text2)
                }
              }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow).fill(Theme.card))
          }

          if hasMore {
            Button("加载更多") { Task { await load(more: true) } }
              .buttonStyle(.plain)
              .font(Theme.caption(.semibold))
              .foregroundStyle(Theme.accent)
              .disabled(loading)
          } else if !loading && items.isEmpty && error == nil {
            Text("暂无评论").font(Theme.body()).foregroundStyle(Theme.text2)
          }
          if loading { ProgressView().controlSize(.small) }
        }
        .padding(16)
      }
      .spotifyScrollbar()
    }
    .padding(16)
    .background(Theme.bg)
    .preferredColorScheme(.dark)
    .task { await load(more: false) }
    .onChange(of: kind) { _, _ in Task { await load(more: false) } }
  }

  private func load(more: Bool) async {
    loading = true
    defer { loading = false }
    error = nil
    let target = more ? page + 1 : 1
    do {
      let r = try await AnyListenResource.musicComment(
        source: music.source, music: music, type: kind.rawValue, page: target, limit: 20
      )
      page = target
      total = r.total
      items = more ? items + r.list : r.list
    } catch let e {
      error = e.localizedDescription
      if !more { items = [] }
    }
  }
}
