import Foundation

// MARK: - QQ 归一化（移植 qqNormalize.ts）
// id 口径：song.id = songmid；publicId = 数字 songid；lyricIds["qq"] = songmid；data.songId 留数字 id。

enum QQModels {

    private static let albumCoverBase = "https://y.gtimg.cn/music/photo_new/T002R300x300M000"

    static func pick(_ raw: Any?, _ keys: String...) -> Any? {
        let d = SourceJSON.dict(raw)
        for key in keys {
            if let v = d[key] {
                if let s = v as? String, s.isEmpty { continue }
                return v
            }
        }
        return nil
    }

    private static func text(_ value: Any?) -> String {
        guard let v = value else { return "" }
        return String(describing: v).trimmingCharacters(in: .whitespaces)
    }

    // MARK: 歌曲

    static func mapSong(_ raw: Any) -> Song? {
        let item = SourceJSON.dict(raw)
        let album = SourceJSON.dict(item["album"])
        let file = SourceJSON.dict(item["file"])

        let songMid = text(pick(item, "mid", "songmid", "qqMid"))
        let numericId = Int(Double(text(pick(item, "songid", "songId", "id"))) ?? 0)
        let songIdNum = numericId > 0 ? numericId : 0

        let albumMid = text(
            pick(album, "mid", "albummid", "albumMid") ?? pick(item, "albummid", "albumMid")
        )
        let albumId = !albumMid.isEmpty ? albumMid : text(pick(album, "id", "albumid"))
        let mediaMid = text(pick(file, "media_mid", "mediaMid") ?? pick(item, "mediaMid"))

        let durationMs = Double(text(pick(item, "durationMs"))).map { Int($0) }
        let intervalSec = Double(text(pick(item, "interval", "duration"))) ?? 0
        let duration = (durationMs ?? 0) > 0 ? durationMs! : (intervalSec > 0 ? Int(intervalSec * 1000) : nil)

        let albumName = text(pick(album, "name", "title", "albumname"))
        let coverUrl = coverUrl(album: album, albumMid: albumMid)

        let name = text(pick(item, "title", "name", "songname"))
        let originalName = text(pick(item, "name"))
        let artists = normalizeArtists(item)

        var data: [String: JSONValue] = [:]
        data["songId"] = .string(String(songIdNum))
        data["songMid"] = .string(songMid)
        if !albumMid.isEmpty { data["albumMid"] = .string(albumMid) }
        if !mediaMid.isEmpty { data["mediaMid"] = .string(mediaMid) }
        if !originalName.isEmpty && originalName != name {
            data["originalName"] = .string(originalName)
        }

        let lyricIds: [String: String]? = songMid.isEmpty ? nil : ["qq": songMid]
        let publicId: String? = (!songMid.isEmpty && songIdNum > 0) ? String(songIdNum) : nil
        let fallbackId = songMid.isEmpty ? UUID().uuidString : songMid

        return Song(
            source: "qq", id: fallbackId, title: name.isEmpty ? "未知曲目" : name,
            artists: artists,
            album: AlbumRef(id: albumId.isEmpty ? "qq-album" : albumId,
                            name: albumName.isEmpty ? "未知专辑" : albumName,
                            coverUrl: coverUrl),
            durationMs: duration, coverUrl: coverUrl, publicId: publicId,
            lyricIds: lyricIds, data: data
        )
    }

    private static func normalizeArtists(_ item: [String: Any]) -> [ArtistRef] {
        guard let singers = pick(item, "singer", "singers", "artists") as? [Any] else { return [] }
        return singers.compactMap { (singer: Any) -> ArtistRef? in
            let d = SourceJSON.dict(singer)
            let mid = text(pick(d, "mid", "singermid", "singerMID", "singerMid"))
            let name = text(pick(d, "name", "title", "singername"))
            guard !name.isEmpty else { return nil }
            return ArtistRef(id: mid.isEmpty ? "qq-artist-\(name)" : mid, name: name)
        }
    }

    private static func coverUrl(album: [String: Any], albumMid: String) -> String? {
        if let raw = pick(album, "coverUrl", "picUrl") as? String, !raw.isEmpty { return raw }
        guard !albumMid.isEmpty else { return nil }
        return "\(albumCoverBase)\(albumMid).jpg?max_age=2592000"
    }

    // MARK: id 取值

    static func songMid(of song: Song) -> String {
        let byData = song.data?["songMid"]?.stringValue ?? ""
        if !byData.isEmpty { return byData }
        if let byLyric = song.lyricIds?["qq"], !byLyric.isEmpty { return byLyric }
        return song.id.range(of: #"^\d+$"#, options: .regularExpression) == nil ? song.id : ""
    }

    static func numericSongId(of song: Song) -> Int? {
        let raw = song.data?["songId"]?.stringValue ?? song.id
        let value = Int(raw)
        return (value ?? 0) > 0 ? value : nil
    }

    // MARK: 歌单

    static func mapPlaylistSummary(_ raw: Any) -> PlaylistSummary? {
        let d = SourceJSON.dict(raw)
        let id = text(pick(d, "tid", "dissid", "id", "dirId"))
        guard !id.isEmpty else { return nil }
        let name = text(pick(d, "dirName", "dirname", "dissname", "title", "name"))
        let coverRaw = pick(d, "bigpicUrl", "picUrl", "picurl", "coverUrl") as? String
        let trackCount = SourceJSON.int(pick(d, "songNum", "songnum", "trackCount"))
        let creator = SourceJSON.dict(d["creator"])
        let creatorName = text(pick(creator, "nick", "nickname", "name"))
        return PlaylistSummary(source: "qq", id: id, name: name,
                              coverUrl: coverRaw.flatMap { $0.isEmpty ? nil : $0 },
                              trackCount: trackCount,
                              creator: creatorName.isEmpty ? nil : creatorName)
    }
}
