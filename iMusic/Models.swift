import Foundation

// MARK: - 对标原项目类型 (100% Swift 6 Sendable 完备)
// src/common/types/user_api.d.ts + music.d.ts + app_setting.d.ts (common.apiSource)

/// 音乐平台源，对标 LX.Source
enum MusicSource: String, CaseIterable, Codable, Hashable, Sendable {
  case kw, kg, tx, wy, mg, local
  /// GD音乐台扩展提供的额外平台（extensions/gdstudio/src/identity.ts）
  case gdNetease = "gd-netease"
  case gdKuwo = "gd-kuwo"
  case gdTencent = "gd-tencent"
  case gdJoox = "gd-joox"
  case gdTidal = "gd-tidal"
  case gdQobuz = "gd-qobuz"
  case gdBilibili = "gd-bilibili"
  case gdApple = "gd-apple"
  case gdYtmusic = "gd-ytmusic"
  case gdSpotify = "gd-spotify"
  /// 显示名唯一来源：SourceRegistry（加新源只改注册处）
  var displayName: String {
    let name = SourceRegistry.capability(id: rawValue)?.displayName ?? rawValue
    return "\(name) (\(rawValue))"
  }
}

/// 音质，对标 LX.Quality
enum MusicQuality: String, CaseIterable, Codable, Hashable, Sendable {
  case q128k = "128k"
  case q192k = "192k"
  case q320k = "320k"
  case flac
  case flac24bit
  case wav
  case dolby
  case master

  /// 高->低，用于降级选择（对齐 lx-api-source-loader isolate/index.ts 的降级链）
  static var highToLow: [MusicQuality] {
    [.master, .dolby, .flac24bit, .flac, .wav, .q320k, .q192k, .q128k]
  }
}

enum UserApiAction: String, Codable, Hashable, Sendable {
  case musicUrl, lyric, pic
}

/// 自定义源声明的单个平台能力，对标 LX.UserApi.UserApiSourceInfo
struct UserApiSourceInfo: Codable, Hashable, Sendable {
  var type: String = "music" // 仅支持 "music"
  var actions: [UserApiAction]
  var qualitys: [MusicQuality]
}

/// 自定义源元信息（去 script 版），对标 LX.UserApi.UserApiInfo
/// NOTE: sources 在 JS inited 之前为 nil，inited 之后由宿主过滤填充
struct UserApiInfo: Codable, Identifiable, Hashable, Sendable {
  var id: String
  var name: String
  var description: String
  var author: String
  var homepage: String
  var version: String
  var allowShowUpdateAlert: Bool
  var sources: [String: UserApiSourceInfo]? // key = MusicSource.rawValue（Codable 兼容）
  /// 清单来源标识（nil = 直接 JS 导入），用于 UI 标记与按清单去重
  var manifestURL: String? = nil
  var sourceId: String? = nil
}

/// 含 script 的完整版，对标 LX.UserApi.UserApiInfoFull
/// script 存储格式与原项目一致：`gz_` + base64(zlib.deflate(raw utf8))
/// 见 src/main/modules/userApi/utils.ts deflateScript/inflateScript
struct UserApiInfoFull: Codable, Sendable {
  var id: String
  var name: String
  var description: String
  var author: String
  var homepage: String
  var version: String
  var allowShowUpdateAlert: Bool
  var script: String
  /// 来源清单地址/标识；nil 表示直接导入的 JS 脚本
  var manifestURL: String? = nil
  /// 清单中的稳定 id，用于按清单去重与后续更新
  var sourceId: String? = nil
}

// MARK: - 音源清单（JSON）
// { "sources": [ { "id", "name", "url" } ] }
// 清单只提供索引，JS 仍需按 url 下载后走原有导入管线（头部解析 + 压缩 + 沙箱初始化）

struct ManifestSource: Codable, Hashable, Identifiable, Sendable {
  var id: String
  var name: String
  var url: String
}

struct SourceManifest: Codable, Sendable {
  var sources: [ManifestSource]
}

// MARK: - Music

struct MusicQualityType: Codable, Hashable, Sendable {
  var type: MusicQuality
  var size: String?
}

struct MusicInfo: Identifiable, Hashable, Codable, Sendable {
  /// 10 个 gd-* 源走 GD v1 身份（identity.ts buildMusicId），其余源保持旧格式。
  /// kg 追加 FileHash：对齐 online-metadata kg/musicSearch.ts:53 的 `kg_${Audioid}_${FileHash}`。
  /// song_search_v2 允许同一 Audioid 携带不同 FileHash 出现多行（Grp 子项 / 同曲多专辑版本，
  /// 扩展按 Audioid+FileHash 去重并全部保留），id 只含 Audioid 时这些行会共享同一身份，
  /// 令 ForEach/LazyVStack 身份冲突 → 搜索结果行错位、缺失、出现空白档。
  var id: String {
    let raw = source.rawValue
    if ALGdResourceIds.toGdSource(raw) != nil {
      return ALGdResourceIds.buildHostId(source: ALGdResourceIds.toGdSource(raw) ?? raw, rawId: songmid)
    }
    if raw == MusicSource.kg.rawValue, let hash = extra?["hash"], !hash.isEmpty {
      return "\(raw)_\(songmid)_\(hash)"
    }
    return "\(raw)_\(songmid)"
  }
  var name: String
  var singer: String
  var source: MusicSource
  var songmid: String
  var albumName: String
  var interval: String?
  var qualitys: [MusicQualityType]
  var picUrl: String?
  /// 各源私有字段透传（对标 meta 变体）：kg{hash,albumAudioId} tx{strMediaMid}
  /// mg{copyrightId} + 通用 intervalSecs。供官站歌词/封面兜底使用。
  var extra: [String: String]?

  var availableQualitys: [MusicQuality] { qualitys.map(\.type) }
}

struct LyricInfo: Codable, Hashable, Sendable {
  var lyric: String
  var tlyric: String?
  var rlyric: String?
  var lxlyric: String?
  /// 扩展返回的逐字歌词（online-metadata musicLyric 的 awlyric）
  var awlyric: String? = nil
}

struct UpdateAlert: Hashable, Sendable {
  var name: String
  var log: String
  var updateUrl: String?
}
