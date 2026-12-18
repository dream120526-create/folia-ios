import Foundation
import AVFoundation

// MARK: - 本地音频元数据读取（AVFoundation：标签 / 封面 / 内嵌歌词 / 同名 .lrc 侧车）

struct LocalFileMetadata: Sendable {
    var title: String
    var artistNames: [String]
    var albumName: String
    var albumArtist: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var durationMs: Int?
    var coverData: Data?
    var embeddedLyric: String?
}

enum LocalMetadataReader {

    /// 支持的音频后缀（导入与扫描共用）。
    static let audioExtensions: Set<String> = [
        "mp3", "flac", "m4a", "aac", "wav", "ogg", "opus", "oga", "ape", "wma", "mp4",
    ]

    static func isAudioFile(_ url: URL) -> Bool {
        Self.audioExtensions.contains(url.pathExtension.lowercased())
    }

    static func read(url: URL) async -> LocalFileMetadata {
        readSync(url: url)
    }

    static func readSync(url: URL) -> LocalFileMetadata {
        let asset = AVAsset(url: url)
        let durationMs = CMTimeGetSeconds(asset.duration) * 1000
        let duration: Int? = durationMs.isFinite && durationMs > 0 ? Int(durationMs) : nil

        let items = Self.flattenMetadata(asset)
        func item(_ key: AVMetadataKey) -> AVMetadataItem? {
            items.first { ($0.key as? AVMetadataKey) == key }
        }
        func text(_ key: AVMetadataKey) -> String? {
            guard let item = item(key), let value = item.value else { return nil }
            let text = (value as? String) ?? String(describing: value)
            return text.isEmpty ? nil : text
        }
        func number(_ key: AVMetadataKey) -> Int? {
            guard let s = text(key) else { return nil }
            return Int(s)
        }
        func textAny(_ keys: [AVMetadataKey]) -> String? {
            for key in keys { if let t = text(key) { return t } }
            return nil
        }
        func numberAny(_ keys: [AVMetadataKey]) -> Int? {
            for key in keys { if let n = number(key) { return n } }
            return nil
        }

        let rawTitle = text(.commonKeyTitle)
        let rawArtist = text(.commonKeyArtist)
        let albumArtist = textAny([.iTunesMetadataKeyAlbumArtist])
        let album = text(.commonKeyAlbumName)
        let genre = textAny([.iTunesMetadataKeyUserGenre, .quickTimeMetadataKeyGenre])
        let year = numberAny([.id3MetadataKeyYear])
        let trackNumber = numberAny([.iTunesMetadataKeyTrackNumber, .id3MetadataKeyTrackNumber])
        let discNumber = numberAny([.iTunesMetadataKeyDiscNumber])

        // 封面：commonKeyArtwork 的 dataValue。
        var coverData: Data?
        if let artwork = item(.commonKeyArtwork),
           let data = artwork.dataValue as? Data {
            coverData = data
        }

        // 内嵌歌词：iTunes/ID3 文本歌词键。
        var embeddedLyric: String?
        for lyricKey in [AVMetadataKey.iTunesMetadataKeyLyrics, .id3MetadataKeyUnsynchronizedLyric] {
            if let lyricItem = item(lyricKey),
               let value = lyricItem.value as? String {
                embeddedLyric = value.isEmpty ? nil : value
                break
            }
        }

        let title = rawTitle ?? Self.fallbackTitle(from: url)
        let artists = Self.splitArtists(rawArtist)
        return LocalFileMetadata(
            title: title,
            artistNames: artists,
            albumName: album ?? "",
            albumArtist: albumArtist,
            genre: genre,
            year: year,
            trackNumber: trackNumber,
            discNumber: discNumber,
            durationMs: duration,
            coverData: coverData,
            embeddedLyric: embeddedLyric
        )
    }

    /// 同名侧车 .lrc：与音频文件同目录、同主名。
    static func sidecarLyricURL(for audioURL: URL) -> URL? {
        let base = audioURL.deletingPathExtension()
        let lrc = base.appendingPathExtension("lrc")
        return FileManager.default.fileExists(atPath: lrc.path) ? lrc : nil
    }

    /// 与文件主名匹配的封面/歌词旁车（供目录扫描配对）。
    static func baseName(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    private static func flattenMetadata(_ asset: AVAsset) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []
        items.append(contentsOf: asset.metadata)
        for format in asset.availableMetadataFormats {
            if let formatItems = try? asset.metadata(forFormat: format) {
                items.append(contentsOf: formatItems)
            }
        }
        return items
    }

    private static func splitArtists(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        let parts = raw.split(separator: #/[、,&/]| feat\.? |ft\.? /#).map(String.init)
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func fallbackTitle(from url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}
