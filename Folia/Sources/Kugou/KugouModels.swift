import Foundation

// MARK: - 酷狗响应归一化（移植 kugouProvider.ts 的容错取值与歌曲映射）
// 歌曲 id = 大写 hash；lyricIds["kugou"] = hash。

enum KugouModels {

    // MARK: 递归取歌曲数组

    static func extractSongs(_ root: Any?) -> [[String: Any]] {
        let songKeys = ["song_list", "songlist", "songList", "songs", "audios", "list", "lists",
                        "info", "items", "records", "song_info", "songInfo", "data", "result", "response"]
        var queue: [Any] = [dataOf(root)]
        var visited = Set<Int>()
        var result: [[String: Any]] = []

        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let arr = current as? [Any] {
                if arr.contains(where: { isSongPayload($0) }) {
                    return arr.compactMap { SourceJSON.dict($0) }
                }
                for item in arr {
                    if let d = item as? [String: Any] { queue.append(d) }
                }
                continue
            }
            guard let dict = current as? [String: Any] else { continue }
            let fingerprint = dict.keys.sorted().joined(separator: "|").hashValue
            if visited.contains(fingerprint) { continue }
            visited.insert(fingerprint)
            if isSongPayload(dict) { return [dict] }
            for key in songKeys {
                if let value = dict[key] { queue.append(value) }
            }
        }
        return result
    }

    private static func dataOf(_ raw: Any?) -> Any? {
        guard let raw = raw else { return nil }
        let dict = SourceJSON.dict(raw)
        if let d = dict["data"] { return d }
        if let body = dict["body"] as? [String: Any] {
            if let d = body["data"] { return d }
            return body
        }
        return raw
    }

    private static func isSongPayload(_ raw: Any) -> Bool {
        let d = SourceJSON.dict(raw)
        let base = SourceJSON.dict(d["base"])
        return valueOf(d, "FileHash", "fileHash", "hash", "Hash", "songid", "songId",
                       "SongName", "songname", "songName", "ori_audio_name", "audio_name") != nil
            || valueOf(base, "songid", "songId", "songname", "songName") != nil
    }

    // MARK: 取值

    private static func valueOf(_ raw: Any?, _ keys: String...) -> Any? {
        let d = SourceJSON.dict(raw)
        for key in keys {
            if let v = d[key] { return v }
        }
        return nil
    }

    static func hash(of raw: Any?) -> String {
        let d = SourceJSON.dict(raw)
        let audioInfo = SourceJSON.dict(d["audio_info"] ?? d["audioInfo"])
        let base = SourceJSON.dict(d["base"])
        var value = valueOf(d, "FileHash", "fileHash", "hash", "Hash", "audio_hash", "audioHash", "kgHash")
            ?? valueOf(audioInfo, "hash", "hash_128")
            ?? valueOf(base, "hash")
        if let v = value { value = v }
        return String(describing: value ?? "").uppercased()
    }

    private static func cover(of raw: Any?) -> String? {
        let d = SourceJSON.dict(raw)
        let albumInfo = SourceJSON.dict(d["album_info"] ?? d["albumInfo"])
        let audioInfo = SourceJSON.dict(d["audio_info"] ?? d["audioInfo"])
        let transParam = SourceJSON.dict(audioInfo["trans_param"] ?? audioInfo["transParam"] ?? d["trans_param"] ?? d["transParam"])
        var value = valueOf(albumInfo, "sizable_cover", "cover")
            ?? valueOf(SourceJSON.dict(d["albumInfo"]), "sizable_cover", "cover")
            ?? valueOf(audioInfo["trans_param"], "union_cover")
            ?? valueOf(transParam, "union_cover")
            ?? valueOf(d, "sizable_cover", "Image", "image", "img", "pic", "picUrl", "cover", "coverUrl")
        guard let v = value else { return nil }
        var cover = String(describing: v).trimmingCharacters(in: .whitespaces)
        cover = cover.replacingOccurrences(of: "{size}", with: "1024")
        if cover.range(of: #"^\d{8,}\.(jpe?g|png|webp)$"#, options: .regularExpression) != nil {
            return "https://c1.kgimg.com/stdmusic/1024/\(String(cover.prefix(8)))/\(cover)"
        }
        if cover.hasPrefix("//") { cover = "https:\(cover)" }
        return cover.replacingOccurrences(of: "http:", with: "https:")
    }

    private static func artists(of raw: Any?) -> [ArtistRef] {
        let d = SourceJSON.dict(raw)
        let singers = valueOf(d, "Singers", "singers", "singerinfo", "authors", "artists")
        if let arr = singers as? [Any] {
            return arr.enumerated().compactMap { (index: Int, artist: Any) -> ArtistRef? in
                let base = SourceJSON.dict(artist)
                let authorId = valueOf(base, "author_id", "authorId") ?? valueOf(base, "id")
                let idText = authorId.map { String(describing: $0) } ?? ""
                let name = String(describing: valueOf(base, "name", "author_name", "singername") ?? "")
                guard !name.isEmpty else { return nil }
                return ArtistRef(id: idText.isEmpty ? "kugou-artist-\(index)" : idText, name: name)
            }
        }
        let names = String(describing: valueOf(d, "SingerName", "singername", "author_name", "Singer") ?? "")
            .components(separatedBy: CharacterSet(charactersIn: "、,&/")).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return names.enumerated().map { index, name in
            ArtistRef(id: "kugou-artist-\(index)-\(name)", name: name)
        }
    }

    // MARK: 歌曲映射

    static func mapSong(_ raw: Any) -> Song? {
        let d = SourceJSON.dict(raw)
        let base = SourceJSON.dict(d["base"])
        let audioInfo = SourceJSON.dict(d["audio_info"] ?? d["audioInfo"])
        let hash = hash(of: d)
        let rawArtists = artists(of: d)

        let nestedAlbum = SourceJSON.dict(d["album_info"] ?? d["albumInfo"] ?? d["album"])
        let albumId = valueOf(d, "AlbumID", "album_id", "albumId")
            ?? valueOf(nestedAlbum, "album_id", "albumId")
            ?? valueOf(base, "album_id", "albumId")
        let albumName = String(describing: valueOf(d, "AlbumName", "album_name", "albumName", "albumname")
            ?? valueOf(nestedAlbum, "name", "album_name", "albumName")
            ?? valueOf(base, "album_name", "albumName") ?? "")

        // 酷狗 timelength 字段固定毫秒（短曲目不能因 <10000 被当作秒再 ×1000）；
        // Duration/duration 字段历史上存在秒/毫秒混用，保留启发式换算。
        let msRaw = valueOf(d, "timelen", "timeLength", "timelength", "time_length")
            ?? valueOf(audioInfo, "timelength")
        let secondsRaw = valueOf(d, "Duration", "duration") ?? valueOf(audioInfo, "duration", "duration_128")
        let durationMs: Int
        if let msRaw, let value = Double(String(describing: msRaw)), value > 0 {
            durationMs = Int(value)
        } else if let secondsRaw, let value = Double(String(describing: secondsRaw)), value > 0 {
            durationMs = value < 10000 ? Int(value * 1000) : Int(value)
        } else {
            durationMs = 0
        }

        let mixSongId = valueOf(d, "MixSongID", "mixsongid", "mixSongId") ?? valueOf(base, "MixSongID")
        let albumAudioId = valueOf(d, "album_audio_id", "albumAudioId") ?? valueOf(base, "album_audio_id")
        let albumIdText = albumId.map { String(describing: $0) } ?? ""

        var data: [String: JSONValue] = [:]
        data["hash"] = .string(hash)
        if let mixSongId { data["mixSongId"] = .string(String(describing: mixSongId)) }
        if let albumAudioId { data["albumAudioId"] = .string(String(describing: albumAudioId)) }
        data["catalogLookupId"] = .string(String(describing: albumAudioId ?? mixSongId ?? ""))
        if !albumIdText.isEmpty { data["albumId"] = .string(albumIdText) }

        var rawTitle = String(describing: valueOf(
            d, "SongName", "songname", "songName", "ori_audio_name", "oriAudioName",
            "OriSongName", "ori_song_name", "oriSongName", "FileName", "filename", "name", "audio_name")
            ?? valueOf(audioInfo, "ori_audio_name", "audio_name", "audioName")
            ?? valueOf(base, "SongName", "songname", "songName", "audio_name") ?? "")

        // 拆分「艺人 - 标题」前缀。
        let splitRegex = try? NSRegularExpression(pattern: #"^(.+?)\s+-\s+(.+)$"#)
        var title = rawTitle
        if let splitRegex, rawArtists.isEmpty {
            let ns = rawTitle as NSString
            if let match = splitRegex.firstMatch(in: rawTitle, range: NSRange(location: 0, length: ns.length)) {
                let artistPart = ns.substring(with: match.range(at: 1))
                let titlePart = ns.substring(with: match.range(at: 2))
                let artistNames = artistPart.components(separatedBy: CharacterSet(charactersIn: "、,&/"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !artistNames.isEmpty {
                    title = titlePart
                    let artists = artistNames.enumerated().map { idx, name in
                        ArtistRef(id: "kugou-artist-\(idx)-\(name)", name: name)
                    }
                    return makeSong(hash: hash, title: title, artists: artists, albumId: albumIdText,
                                    albumName: albumName, durationMs: durationMs, data: data, raw: d)
                }
            }
        }
        return makeSong(hash: hash, title: title, artists: rawArtists, albumId: albumIdText,
                        albumName: albumName, durationMs: durationMs, data: data, raw: d)
    }

    private static func makeSong(hash: String, title: String, artists: [ArtistRef],
                                 albumId: String, albumName: String, durationMs: Int,
                                 data: [String: JSONValue], raw: [String: Any]) -> Song {
        let coverUrl = cover(of: raw)
        var lyricIds: [String: String]?
        if !hash.isEmpty { lyricIds = ["kugou": hash] }
        return Song(
            source: "kugou", id: hash.isEmpty ? UUID().uuidString : hash,
            title: title.isEmpty ? "未知曲目" : title, artists: artists,
            album: AlbumRef(id: albumId, name: albumName.isEmpty ? "未知专辑" : albumName, coverUrl: coverUrl),
            durationMs: durationMs > 0 ? durationMs : nil, coverUrl: coverUrl,
            lyricIds: lyricIds, data: data
        )
    }

    // MARK: 歌单映射

    static func mapPlaylistSummary(_ raw: Any) -> PlaylistSummary? {
        let d = SourceJSON.dict(raw)
        let id = String(describing: valueOf(d, "global_collection_id", "collection_id", "id", "listid") ?? "")
        guard !id.isEmpty else { return nil }
        let name = String(describing: valueOf(d, "title", "name", "collection_name") ?? id)
        let coverUrl = cover(of: d)
        let trackCount = SourceJSON.int(valueOf(d, "song_count", "trackCount", "songCount"))
        return PlaylistSummary(source: "kugou", id: id, name: name, coverUrl: coverUrl,
                              trackCount: trackCount, creator: SourceJSON.string(valueOf(d, "author_name", "nickname")))
    }
}
