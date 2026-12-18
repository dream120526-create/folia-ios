import Foundation

// MARK: - 本地音源（id="local"）
// 曲目来自 LocalLibraryStore；播放为沙盒文件直链；歌词取同名 .lrc 侧车或内嵌原文。

@MainActor
public final class LocalAudioSource: AudioSource {
    public static let shared = LocalAudioSource()

    public let store: LocalLibraryStore

    public init(store: LocalLibraryStore? = nil) {
        self.store = store ?? LocalLibraryStore()
    }

    public var id: String { "local" }
    public var displayName: String { "本地音乐" }
    public var markGlyph: String { "本" }
    public var markColorHex: String { "#7C8AA5" }
    public var availability: SourceAvailability { .ready }
    public var capabilities: SourceCapabilities {
        [.search, .songs, .playbackAudio, .lyrics, .library, .catalog, .covers]
    }
    public var supportedQualities: [AudioQuality] { [.lossless, .high320, .low128] }

    // MARK: search@1 / songs@1

    public func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let all = store.searchSongs(keyword)
        let start = min(max(page - 1, 0) * pageSize, all.count)
        let end = min(start + pageSize, all.count)
        let slice = start < end ? Array(all[start..<end]) : []
        return SearchPage(songs: slice, total: all.count, hasMore: end < all.count)
    }

    public func song(id: String) async throws -> Song? {
        guard let track = store.track(byID: id) else { return nil }
        return makeSong(track)
    }

    // MARK: playback.audio@1

    public func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        guard let localPath = song.localPath ?? song.data?["localPath"]?.stringValue else {
            throw SourceError(.notAvailable, "本地曲目缺少文件路径")
        }
        let url = AppPaths.localMusic.appendingPathComponent(localPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SourceError(.notAvailable, "本地文件已不存在：\(localPath)")
        }
        return AudioStream(url: url, quality: .lossless, mimeType: MIMEType(for: url.pathExtension))
    }

    // MARK: lyrics@1

    public func lyrics(for song: Song) async throws -> LyricData? {
        guard let track = store.track(byID: song.id) else { return nil }
        var raw: String?
        if let sidecar = track.sidecarLyricPath {
            let url = AppPaths.localMusic.appendingPathComponent(sidecar)
            raw = try? String(contentsOf: url, encoding: .utf8)
        }
        if raw == nil { raw = track.embeddedLyric }
        guard let raw, !raw.isEmpty else { return nil }
        return LyricTextParser().parse(raw)
    }

    // MARK: catalog@1

    public func album(id: String) async throws -> PlaylistDetail {
        let songs = store.songs(inAlbum: id)
        let summary = PlaylistSummary(source: self.id, id: id, name: id, trackCount: songs.count)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func artistTopSongs(id: String) async throws -> [Song] {
        store.songs(byArtist: id)
    }

    public func coverURL(for song: Song, size: Int) -> URL? {
        song.coverUrl.flatMap(URL.init(string:))
    }

    // MARK: 未支持能力（默认实现抛 notAvailable，此处仅显式声明）

    public func userPlaylists() async throws -> [PlaylistSummary] { [] }
    public func favoriteSongs() async throws -> [Song] { [] }
    public func dailyRecommendations() async throws -> [Song] { [] }
    public func isLiked(song: Song) async throws -> Bool { false }

    // MARK: 内部

    private func makeSong(_ track: LocalTrack) -> Song {
        let artists = track.artistNames.map { ArtistRef(id: $0, name: $0) }
        let album = AlbumRef(id: track.albumName, name: track.albumName.isEmpty ? "未知专辑" : track.albumName)
        var coverUrl: String?
        if let coverFileName = track.coverFileName {
            coverUrl = AppPaths.imageCache.appendingPathComponent("local").appendingPathComponent(coverFileName).absoluteString
        }
        var data: [String: JSONValue] = ["localPath": .string(track.relativePath)]
        if let genre = track.genre { data["genre"] = .string(genre) }
        if let year = track.year { data["year"] = .number(Double(year)) }
        return Song(
            source: self.id, id: track.id, title: track.title, artists: artists,
            album: album, durationMs: track.durationMs, coverUrl: coverUrl,
            data: data, localPath: track.relativePath
        )
    }
}

private func MIMEType(for ext: String) -> String {
    switch ext.lowercased() {
    case "mp3": return "audio/mpeg"
    case "flac": return "audio/flac"
    case "m4a", "aac": return "audio/aac"
    case "wav": return "audio/wav"
    case "ogg", "oga": return "audio/ogg"
    case "opus": return "audio/opus"
    case "ape": return "audio/ape"
    case "wma": return "audio/x-ms-wma"
    default: return "audio/*"
    }
}
