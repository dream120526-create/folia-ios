import Foundation

// MARK: - Spotify 响应归一化（对齐上游 spotifyNormalize.ts；未知字段不猜）

enum SpotifyNormalize {

    static let likedPlaylistID = "liked"

    static func spotifyId(uri: String, kind: String) -> String? {
        let pattern = "^spotify:(?:user:[^:]+:)?\(kind):([0-9A-Za-z]{22})$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: uri, range: NSRange(uri.startIndex..., in: uri)) else { return nil }
        guard let range = Range(match.range(at: 1), in: uri) else { return nil }
        return String(uri[range])
    }

    static func spotifyUri(kind: String, id: String) -> String {
        "spotify:\(kind):\(id)"
    }

    static func pictureOf(_ sources: Any?) -> String? {
        let rows = SpotifyJSON.array(sources)
        guard !rows.isEmpty else { return nil }
        let largest = rows.reduce(rows[0]) { (best: Any, source: Any) in
            let w = SpotifyJSON.int(SpotifyJSON.object(source)["width"]) ?? 0
            let bw = SpotifyJSON.int(SpotifyJSON.object(best)["width"]) ?? 0
            return w > bw ? source : best
        }
        return SpotifyJSON.string(SpotifyJSON.object(largest)["url"]).nilIfEmpty
    }

    static func artistsOf(_ rows: Any?) -> [ArtistRef] {
        SpotifyJSON.array(rows).compactMap { row in
            let obj = SpotifyJSON.object(row)
            let uri = SpotifyJSON.string(obj["uri"])
            let id = spotifyId(uri: uri, kind: "artist") ?? uri.split(separator: ":").last.map(String.init) ?? ""
            let profile = SpotifyJSON.object(obj["profile"])
            let name = SpotifyJSON.string(profile["name"]).nilIfEmpty
            guard let name else { return nil }
            return ArtistRef(id: id, name: name)
        }
    }

    static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }

    /// 歌曲归一化；`beside` 提供同页专辑上下文（`{uri, name, coverArt}`）。非曲目（播客单集等）返回 nil。
    static func songOf(_ track: Any?, beside: Any? = nil) -> Song? {
        let obj = SpotifyJSON.object(track)
        // 播客单集、读不出、uri 类型不符的行去掉。
        if let type = obj["__typename"] as? String, type != "Track" { return nil }
        let uri = SpotifyJSON.string(obj["uri"])
        let id = spotifyId(uri: uri, kind: "track")
        let title = SpotifyJSON.string(obj["name"])
        guard let id, !title.isEmpty else { return nil }

        let artistRows = SpotifyJSON.array(SpotifyJSON.object(obj["artists"])["items"])
        let artists = artistsOf(artistRows)

        // 上游专辑字段为 albumOfTrack（不是 album）；beside 仅在专辑节点缺失时回退。
        var albumNode = SpotifyJSON.object(obj["albumOfTrack"])
        if albumNode.isEmpty, let beside { albumNode = SpotifyJSON.object(beside) }
        let albumUri = SpotifyJSON.string(albumNode["uri"])
        let albumId = spotifyId(uri: albumUri, kind: "album")
        let albumName = SpotifyJSON.string(albumNode["name"])
        let albumCover = pictureOf(SpotifyJSON.object(albumNode["coverArt"])["sources"])
        let album = AlbumRef(id: albumId ?? "", name: albumName, coverUrl: albumCover)

        let durationMs = SpotifyJSON.int(SpotifyJSON.object(obj["duration"])["totalMilliseconds"])
            ?? SpotifyJSON.int(SpotifyJSON.object(obj["trackDuration"])["totalMilliseconds"]) ?? 0
        let cover = albumCover ?? pictureOf(SpotifyJSON.object(obj["coverArt"])["sources"])

        return Song(
            source: "spotify", id: id, title: title,
            artists: artists.isEmpty ? [ArtistRef(id: "", name: "Spotify")] : artists,
            album: album, durationMs: durationMs, coverUrl: cover,
            lyricIds: ["spotify": id],
            data: ["spotifyId": .string(id)])
    }

    static func playlistOf(_ row: Any?) -> PlaylistSummary? {
        let obj = SpotifyJSON.object(row)
        let uri = SpotifyJSON.string(obj["uri"])
        guard let id = spotifyId(uri: uri, kind: "playlist") else { return nil }
        let name = SpotifyJSON.string(obj["name"])
        let images = SpotifyJSON.array(obj["images"])
        let cover = images.first.flatMap { pictureOf(SpotifyJSON.object($0)["sources"]) }
        let creator = SpotifyJSON.string(SpotifyJSON.object(SpotifyJSON.object(obj["ownerV2"])["data"])["name"])
        let trackCount = SpotifyJSON.int(SpotifyJSON.object(obj["content"])["totalCount"])
        return PlaylistSummary(
            source: "spotify", id: id, name: name, coverUrl: cover,
            trackCount: trackCount, creator: creator.isEmpty ? nil : creator)
    }

    static func albumOf(_ row: Any?) -> AlbumRef? {
        let obj = SpotifyJSON.object(row)
        let uri = SpotifyJSON.string(obj["uri"])
        let id = spotifyId(uri: uri, kind: "album")
        let name = SpotifyJSON.string(obj["name"])
        guard id != nil || !name.isEmpty else { return nil }
        let cover = pictureOf(SpotifyJSON.object(obj["coverArt"])["sources"])
        return AlbumRef(id: id ?? "", name: name, coverUrl: cover)
    }

    static func artistOf(_ row: Any?) -> ArtistRef? {
        let obj = SpotifyJSON.object(row)
        let uri = SpotifyJSON.string(obj["uri"])
        let id = spotifyId(uri: uri, kind: "artist")
        let name = SpotifyJSON.string(SpotifyJSON.object(obj["profile"])["name"])
        guard id != nil || !name.isEmpty else { return nil }
        return ArtistRef(id: id ?? "", name: name)
    }

    /// 毫秒 → LRC `mm:ss.ff`（对齐上游 lrcTimestamp；无时间当没有交跨源匹配）。
    static func lrcTimestamp(_ ms: Int) -> String {
        let total = max(0, ms)
        let minutes = total / 60_000
        let seconds = (total % 60_000) / 1000
        let hundredths = (total % 1000) / 10
        return String(format: "%02d:%02d.%02d", minutes, seconds, hundredths)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
