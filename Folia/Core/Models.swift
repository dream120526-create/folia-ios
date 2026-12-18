import Foundation

// MARK: - 歌曲模型（对齐上游 FoliumSourceSong / mods/folium.d.ts:3307）

public struct ArtistRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct AlbumRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var coverUrl: String?
    public init(id: String, name: String, coverUrl: String? = nil) {
        self.id = id; self.name = name; self.coverUrl = coverUrl
    }
}

public struct ReplayGain: Codable, Hashable, Sendable {
    public var trackGainDb: Double?
    public var trackPeak: Double?
    public var albumGainDb: Double?
    public var albumPeak: Double?
    public init(trackGainDb: Double? = nil, trackPeak: Double? = nil,
                albumGainDb: Double? = nil, albumPeak: Double? = nil) {
        self.trackGainDb = trackGainDb; self.trackPeak = trackPeak
        self.albumGainDb = albumGainDb; self.albumPeak = albumPeak
    }
}

/// 一首歌。`source` + `id` 全局唯一（对齐上游歌曲 `source` 命名：内置短 id 如 "kugou"）。
public struct Song: Codable, Hashable, Identifiable, Sendable {
    public var source: String
    public var id: String
    public var publicId: String?
    public var title: String
    public var artists: [ArtistRef]
    public var album: AlbumRef?
    /// 毫秒；未知为 nil（对齐上游 durationMs）
    public var durationMs: Int?
    public var coverUrl: String?
    public var aliases: [String]?
    public var translatedTitles: [String]?
    public var kind: String?
    public var variant: String?
    public var pureMusic: Bool?
    public var video: Bool?
    /// 其它音源认识的歌词 id：{ "qq": songmid, "kugou": hash, "netease": 数字id }
    public var lyricIds: [String: String]?
    public var replayGain: ReplayGain?
    /// 音源私有数据（JSON 可编码值），随队列/历史保存
    public var data: [String: JSONValue]?
    /// 本地文件的沙盒相对路径（仅 local 音源）
    public var localPath: String?

    public var uid: String { "\(source):\(id)" }
    public var artistNames: String { artists.map(\.name).joined(separator: " / ") }
    public var durationSec: Double? { durationMs.map { Double($0) / 1000.0 } }

    public init(source: String, id: String, title: String, artists: [ArtistRef],
                album: AlbumRef? = nil, durationMs: Int? = nil, coverUrl: String? = nil,
                publicId: String? = nil, lyricIds: [String: String]? = nil,
                data: [String: JSONValue]? = nil, localPath: String? = nil) {
        self.source = source; self.id = id; self.title = title; self.artists = artists
        self.album = album; self.durationMs = durationMs; self.coverUrl = coverUrl
        self.publicId = publicId; self.lyricIds = lyricIds; self.data = data; self.localPath = localPath
    }
}

/// 通用 JSON 值（模组数据、设置调参）
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool)
    case array([JSONValue]), object([String: JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad JSON value") }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }
    public var doubleValue: Double? { if case .number(let n) = self { return n }; return nil }
    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
}

// MARK: - 歌词模型（对齐上游 src/types.ts Line/Word/LyricSyllable）

public struct LyricRuby: Codable, Hashable, Sendable {
    public var text: String
    public var startTime: Double
    public var endTime: Double
    public init(text: String, startTime: Double, endTime: Double) {
        self.text = text; self.startTime = startTime; self.endTime = endTime
    }
}

public struct LyricSyllable: Codable, Hashable, Sendable {
    public var text: String
    public var startTime: Double   // 秒（歌词时钟）
    public var endTime: Double
    public var endsWithSpace: Bool?
    public var ruby: [LyricRuby]?
    public var obscene: Bool?
    public var emptyBeat: Int?
    public init(text: String, startTime: Double, endTime: Double,
                endsWithSpace: Bool? = nil, ruby: [LyricRuby]? = nil) {
        self.text = text; self.startTime = startTime; self.endTime = endTime
        self.endsWithSpace = endsWithSpace; self.ruby = ruby
    }
}

public struct LyricWord: Codable, Hashable, Sendable {
    public var text: String
    public var startTime: Double
    public var endTime: Double
    public var syllables: [LyricSyllable]?
    public init(text: String, startTime: Double, endTime: Double, syllables: [LyricSyllable]? = nil) {
        self.text = text; self.startTime = startTime; self.endTime = endTime; self.syllables = syllables
    }
}

public struct LyricAlternateText: Codable, Hashable, Sendable {
    public var role: String        // "translation" | "romanization" | 自定义
    public var language: String?
    public var text: String
    public var syllables: [LyricSyllable]?
    public init(role: String, language: String? = nil, text: String, syllables: [LyricSyllable]? = nil) {
        self.role = role; self.language = language; self.text = text; self.syllables = syllables
    }
}

public struct LyricBackgroundVocal: Codable, Hashable, Sendable {
    public var text: String
    public var startTime: Double
    public var endTime: Double
    public var words: [LyricWord]
    public var agentId: String?
    public var translation: String?
    public var romanization: String?
    public init(text: String, startTime: Double, endTime: Double, words: [LyricWord],
                agentId: String? = nil, translation: String? = nil, romanization: String? = nil) {
        self.text = text; self.startTime = startTime; self.endTime = endTime; self.words = words
        self.agentId = agentId; self.translation = translation; self.romanization = romanization
    }
}

public struct LyricLine: Codable, Hashable, Identifiable, Sendable {
    public var words: [LyricWord]
    public var startTime: Double
    public var endTime: Double
    public var fullText: String
    public var translation: String?
    public var id: String?
    public var agentId: String?
    public var songPart: String?
    public var blockIndex: Int?
    public var romanization: String?
    public var alternateTexts: [LyricAlternateText]?
    public var backgroundVocal: LyricBackgroundVocal?
    public var backgroundVocals: [LyricBackgroundVocal]?
    public var isChorus: Bool?
    public var chorusEffect: String?      // "bars" | "circles" | "beams"
    public var chorusOrigin: String?      // "source" | "text"
    /// 用户保存的整行分词，join("") == fullText，优先于自动分词
    public var wordSegments: [String]?
    public var autoWordSegments: [String]?

    public var stableId: String { id ?? "\(startTime)-\(fullText)" }

    public init(words: [LyricWord], startTime: Double, endTime: Double, fullText: String,
                translation: String? = nil, romanization: String? = nil, id: String? = nil) {
        self.words = words; self.startTime = startTime; self.endTime = endTime
        self.fullText = fullText; self.translation = translation
        self.romanization = romanization; self.id = id
    }
}

public struct ChorusRange: Codable, Hashable, Sendable {
    public var startTime: Double
    public var endTime: Double
    public init(startTime: Double, endTime: Double) { self.startTime = startTime; self.endTime = endTime }
}

public struct LyricData: Codable, Hashable, Sendable {
    public var lines: [LyricLine]
    public var sourceChorusRanges: [ChorusRange]?
    public var title: String?
    public var artist: String?
    public var isWordByWord: Bool?
    /// 歌词来源音源 id（跨源配歌词时记录）
    public var providerSource: String?
    public var providerSongId: String?
    public init(lines: [LyricLine], isWordByWord: Bool? = nil,
                sourceChorusRanges: [ChorusRange]? = nil,
                providerSource: String? = nil, providerSongId: String? = nil) {
        self.lines = lines; self.isWordByWord = isWordByWord
        self.sourceChorusRanges = sourceChorusRanges
        self.providerSource = providerSource; self.providerSongId = providerSongId
    }
    public static let empty = LyricData(lines: [])

    /// 当前时间所在行下标；未到第一行返回 -1（对齐上游 currentLineIndex 语义）
    public func lineIndex(at time: Double) -> Int {
        guard !lines.isEmpty else { return -1 }
        var lo = 0, hi = lines.count - 1, ans = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].startTime <= time { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }
}

// MARK: - 主题（对齐上游 src/types.ts Theme）

public struct Theme: Codable, Hashable, Sendable {
    public var name: String
    public var backgroundColor: String   // CSS 颜色串（#RRGGBB / #RRGGBBAA / rgb(...)）
    public var primaryColor: String
    public var accentColor: String
    public var secondaryColor: String
    public var fontStyle: String         // "sans" | "serif" | "mono"
    public var fontFamily: String?
    public var fontFamilyStack: [String]?
    public var fontWeight: Int?
    public var animationIntensity: String // "calm" | "normal" | "chaotic"
    public var wordColors: [WordColor]?
    public var lyricsIcons: [String]?
    public var provider: String?
    public var description: String?

    public struct WordColor: Codable, Hashable, Sendable {
        public var word: String
        public var color: String
        public init(word: String, color: String) { self.word = word; self.color = color }
    }

    public init(name: String, backgroundColor: String, primaryColor: String,
                accentColor: String, secondaryColor: String,
                fontStyle: String = "sans", animationIntensity: String = "normal") {
        self.name = name; self.backgroundColor = backgroundColor
        self.primaryColor = primaryColor; self.accentColor = accentColor
        self.secondaryColor = secondaryColor; self.fontStyle = fontStyle
        self.animationIntensity = animationIntensity
    }

    /// 兜底主题：上游无 AI 配色时的深色默认
    public static let fallback = Theme(
        name: "Folia", backgroundColor: "#0B0B10", primaryColor: "#FFFFFF",
        accentColor: "#8B7CF6", secondaryColor: "#A0A0B8")
}

// MARK: - 账号 / 歌单 / 搜索

public struct UserAccount: Codable, Hashable, Sendable {
    public var id: String
    public var nickname: String
    public var avatarUrl: String?
    public var vipType: Int?
    public init(id: String, nickname: String, avatarUrl: String? = nil, vipType: Int? = nil) {
        self.id = id; self.nickname = nickname; self.avatarUrl = avatarUrl; self.vipType = vipType
    }
}

public struct PlaylistSummary: Codable, Hashable, Identifiable, Sendable {
    public var source: String
    public var id: String
    public var name: String
    public var coverUrl: String?
    public var trackCount: Int?
    public var creator: String?
    public var uid: String { "\(source):\(id)" }
    public init(source: String, id: String, name: String, coverUrl: String? = nil,
                trackCount: Int? = nil, creator: String? = nil) {
        self.source = source; self.id = id; self.name = name
        self.coverUrl = coverUrl; self.trackCount = trackCount; self.creator = creator
    }
}

public struct PlaylistDetail: Codable, Hashable, Sendable {
    public var summary: PlaylistSummary
    public var songs: [Song]
    public var description: String?
    public init(summary: PlaylistSummary, songs: [Song], description: String? = nil) {
        self.summary = summary; self.songs = songs; self.description = description
    }
}

public struct SearchPage: Codable, Hashable, Sendable {
    public var songs: [Song]
    public var total: Int?
    public var hasMore: Bool
    public var albums: [AlbumRef]
    public var artists: [ArtistRef]
    public var playlists: [PlaylistSummary]
    public init(songs: [Song], total: Int? = nil, hasMore: Bool = false,
                albums: [AlbumRef] = [], artists: [ArtistRef] = [], playlists: [PlaylistSummary] = []) {
        self.songs = songs; self.total = total; self.hasMore = hasMore
        self.albums = albums; self.artists = artists; self.playlists = playlists
    }
    public static let empty = SearchPage(songs: [])
}

// MARK: - 音质

/// 音质档位（按音源能力过滤后可选）
public enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case low128 = "128k"
    case high320 = "320k"
    case lossless = "flac"
    case hires = "hires"
    case dolby = "dolby"
    public var label: String {
        switch self {
        case .low128: return "标准 128k"
        case .high320: return "极高 320k"
        case .lossless: return "无损 FLAC"
        case .hires: return "Hi-Res"
        case .dolby: return "杜比全景声"
        }
    }
}

public struct AudioStream: Codable, Hashable, Sendable {
    public var url: URL
    public var quality: AudioQuality?
    public var bitrateKbps: Int?
    public var mimeType: String?
    /// 需要附带的请求头（Referer / Cookie / UA 等）
    public var headers: [String: String]?
    /// 过期时间；过期需重新取流
    public var expiresAt: Date?
    public init(url: URL, quality: AudioQuality? = nil, bitrateKbps: Int? = nil,
                mimeType: String? = nil, headers: [String: String]? = nil, expiresAt: Date? = nil) {
        self.url = url; self.quality = quality; self.bitrateKbps = bitrateKbps
        self.mimeType = mimeType; self.headers = headers; self.expiresAt = expiresAt
    }
}