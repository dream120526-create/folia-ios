import Foundation

// MARK: - 本地曲库持久化记录（沙盒相对路径，可随队列/历史保存）

struct LocalTrack: Codable, Identifiable, Hashable, Sendable {
    /// 稳定 id：相对路径的 MD5（路径不变则 id 不变）。
    var id: String
    /// 相对 AppPaths.localMusic 的路径。
    var relativePath: String
    var title: String
    var artistNames: [String]
    var albumName: String
    var albumArtist: String?
    var durationMs: Int?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    /// 缓存封面文件名（Caches/Images/local/<id>.<ext>）；无封面为 nil。
    var coverFileName: String?
    /// 同名 .lrc 侧车文件相对路径；无侧车为 nil。
    var sidecarLyricPath: String?
    /// 内嵌歌词（少见，AVFoundation 可读时记录原文）。
    var embeddedLyric: String?
    var fileSize: Int64
    var modifiedAt: Date
    var addedAt: Date
    /// 所在相对目录（根目录为 ""）。
    var folder: String
    var contentType: String?

    var folderPath: String { folder }
}
