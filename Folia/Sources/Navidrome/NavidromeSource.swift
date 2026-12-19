import Foundation

// MARK: - Navidrome 音源（id="navidrome"）
// Subsonic/OpenSubsonic；映射对齐上游 navidromeService.ts。

public final class NavidromeAudioSource: AudioSource, @unchecked Sendable {

    public static let shared = NavidromeAudioSource()

    private let client: NavidromeClient

    public init(client: NavidromeClient = NavidromeClient()) {
        self.client = client
    }

    public var id: String { "navidrome" }
    public var displayName: String { "Navidrome" }
    public var markGlyph: String { "N" }
    public var markColorHex: String { "#2E7D32" }
    public var capabilities: SourceCapabilities {
        [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog,
         .recommendations, .mutations, .covers]
    }
    public var supportedQualities: [AudioQuality] { [.low128, .high320, .lossless] }

    private var config: NavidromeClient.Config? { NavidromeClient.storedConfig }

    public var availability: SourceAvailability {
        guard config != nil else { return .needsConfiguration("填写 Navidrome 服务器地址与账号") }
        return .ready
    }

    public var currentAccount: UserAccount? { NavidromeClient.storedAccount }
    public var authMethods: [AuthMethod] { [.serverURL] }

    // MARK: auth@1

    public func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        let trimmed = (serverURL ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else {
            throw SourceError(.notConfigured, "缺少 Navidrome 服务器地址")
        }
        let url = trimmed
        let config = NavidromeClient.Config(serverURL: url, username: username, password: password)
        do {
            _ = try await client.getUser(config: config)
        } catch let e as SourceError {
            throw e
        } catch {
            throw SourceHTTPError.make(error, operation: "Navidrome 登录")
        }
        let account = UserAccount(id: username, nickname: username)
        await NavidromeClient.save(serverURL: url, username: username, password: password, account: account)
        return account
    }

    public func logout() async {
        await NavidromeClient.clear()
    }

    // MARK: search@1 / songs@1

    public func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        let result = try await client.search3(
            config: config, query: keyword, songCount: pageSize, songOffset: (page - 1) * pageSize,
            artistCount: 5, albumCount: 10
        )
        let songs = SourceJSON.array(result["song"]).compactMap { mapSong(SourceJSON.dict($0), config: config) }
        let albums = SourceJSON.array(result["album"]).compactMap { mapAlbumRef(SourceJSON.dict($0), config: config) }
        let artists = SourceJSON.array(result["artist"]).compactMap { (item: Any) -> ArtistRef? in
            let d = SourceJSON.dict(item)
            guard let name = SourceJSON.string(d["name"]) else { return nil }
            return ArtistRef(id: SourceJSON.string(d["id"]) ?? name, name: name)
        }
        return SearchPage(songs: songs, total: songs.count, hasMore: songs.count == pageSize,
                          albums: albums, artists: artists)
    }

    public func song(id: String) async throws -> Song? {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        guard let dict = try await client.song(config: config, id: id) else { return nil }
        return mapSong(dict, config: config)
    }

    // MARK: playback.audio@1

    public func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        let songID = song.data?["navidromeId"]?.stringValue ?? song.id
        let format: String?
        switch quality {
        case .low128, .high320: format = "mp3"
        case .lossless, .hires, .dolby: format = nil
        }
        let url = client.streamURL(config: config, songID: songID, format: format)
        // 不再硬写 audio/mpeg：服务器若忽略 format 参数直接回源文件（flac/ogg），错误的 MIME 覆盖会让
        // AVURLAsset（iOS 17+ AVURLAssetOverrideMIMETypeKey）解不了；交给响应头/扩展名嗅探。
        return AudioStream(url: url, quality: quality, mimeType: nil)
    }

    // MARK: lyrics@1

    public func lyrics(for song: Song) async throws -> LyricData? {
        guard let config else { return nil }
        let songID = song.data?["navidromeId"]?.stringValue ?? song.id
        // 优先 OpenSubsonic 结构化歌词；其次普通 getLyrics 原文交解析器。
        if let structured = try await client.lyricsBySongId(config: config, id: songID),
           let first = structured.first {
            if let data = mapStructuredLyric(SourceJSON.dict(first)) { return data }
        }
        if let raw = try await client.lyrics(config: config, artist: song.artistNames, title: song.title),
           !raw.isEmpty {
            return LyricTextParser().parse(raw)
        }
        return nil
    }

    // MARK: catalog@1 / library@1

    public func album(id: String) async throws -> PlaylistDetail {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        guard let dict = try await client.album(config: config, id: id) else {
            throw SourceError(.notAvailable, "专辑不存在：\(id)")
        }
        let songs = SourceJSON.array(dict["song"]).compactMap { mapSong(SourceJSON.dict($0), config: config) }
        let summary = PlaylistSummary(
            source: self.id, id: id,
            name: SourceJSON.string(dict["name"]) ?? SourceJSON.string(dict["title"]) ?? id,
            trackCount: songs.count, creator: SourceJSON.string(dict["artist"])
        )
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func artistTopSongs(id: String) async throws -> [Song] {
        guard let config else { return [] }
        guard let dict = try await client.artist(config: config, id: id) else { return [] }
        let albums = SourceJSON.array(dict["album"]).compactMap { SourceJSON.dict($0) }
        var songs: [Song] = []
        for album in albums.prefix(10) {
            let list = SourceJSON.array(album["song"]).compactMap { mapSong(SourceJSON.dict($0), config: config) }
            songs.append(contentsOf: list)
        }
        return songs
    }

    public func userPlaylists() async throws -> [PlaylistSummary] {
        guard let config else { return [] }
        let lists = try await client.playlists(config: config)
        return lists.compactMap { (dict: [String: Any]) -> PlaylistSummary? in
            guard let id = SourceJSON.string(dict["id"]) else { return nil }
            return PlaylistSummary(
                source: self.id, id: id, name: SourceJSON.string(dict["name"]) ?? id,
                trackCount: SourceJSON.int(dict["songCount"]), creator: SourceJSON.string(dict["owner"])
            )
        }
    }

    public func playlist(id: String) async throws -> PlaylistDetail {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        guard let dict = try await client.playlist(config: config, id: id) else {
            throw SourceError(.notAvailable, "歌单不存在：\(id)")
        }
        let entries = SourceJSON.array(dict["entry"])
        let songs = entries.compactMap { mapSong(SourceJSON.dict($0), config: config) }
        let summary = PlaylistSummary(
            source: self.id, id: id, name: SourceJSON.string(dict["name"]) ?? id,
            trackCount: SourceJSON.int(dict["songCount"]), creator: SourceJSON.string(dict["owner"])
        )
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func favoriteSongs() async throws -> [Song] {
        guard let config else { return [] }
        let starred = try await client.starred(config: config)
        return starred.compactMap { mapSong($0, config: config) }
    }

    public func dailyRecommendations() async throws -> [Song] {
        guard let config else { return [] }
        let albums = try await client.albumList2(config: config, type: "random", size: 30, offset: 0)
        return albums.flatMap { dict in
            SourceJSON.array(dict["song"]).compactMap { mapSong(SourceJSON.dict($0), config: config) }
        }
    }

    // MARK: mutations@1

    public func setLiked(song: Song, liked: Bool) async throws {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        let songID = song.data?["navidromeId"]?.stringValue ?? song.id
        try await client.star(config: config, id: songID, starred: liked)
    }

    public func isLiked(song: Song) async throws -> Bool {
        guard let config else { return false }
        let songID = song.data?["navidromeId"]?.stringValue ?? song.id
        let starred = try await client.starred(config: config)
        return starred.contains { SourceJSON.string($0["id"]) == songID }
    }

    public func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        guard let config else { throw SourceError(.notConfigured, "Navidrome 未配置") }
        let songIds = songs.map { $0.data?["navidromeId"]?.stringValue ?? $0.id }
        try await client.updatePlaylist(config: config, playlistID: id, songIdsToAdd: songIds)
    }

    public func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        throw SourceError(.notAvailable, "Navidrome 移除曲目需按歌曲序号定位，当前版本未开放")
    }

    public func createPlaylist(name: String) async throws -> PlaylistSummary {
        throw SourceError(.notAvailable, "Navidrome 建歌单需 updatePlaylist 接口，当前版本未开放")
    }

    // MARK: covers@1

    public func coverURL(for song: Song, size: Int) -> URL? {
        guard let config, let coverArt = song.data?["coverArt"]?.stringValue else { return nil }
        return client.coverArtURL(config: config, coverArtID: coverArt, size: size)
    }

    // MARK: 映射

    private func mapSong(_ dict: [String: Any], config: NavidromeClient.Config) -> Song? {
        guard let id = SourceJSON.string(dict["id"]) else { return nil }
        let title = SourceJSON.string(dict["title"]) ?? "未知曲目"
        let artistName = SourceJSON.string(dict["artist"]) ?? "未知艺人"
        let artistID = SourceJSON.string(dict["artistId"]) ?? artistName
        let albumName = SourceJSON.string(dict["album"]) ?? "未知专辑"
        let albumID = SourceJSON.string(dict["albumId"]) ?? albumName
        let durationSec = SourceJSON.double(dict["duration"]) ?? 0
        let coverArt = SourceJSON.string(dict["coverArt"])
        let coverUrl = coverArt.map { client.coverArtURL(config: config, coverArtID: $0, size: 600).absoluteString }

        var data: [String: JSONValue] = [
            "navidromeId": .string(id),
        ]
        if let path = SourceJSON.string(dict["path"]) { data["path"] = .string(path) }
        if let bitRate = SourceJSON.int(dict["bitRate"]) { data["bitRate"] = .number(Double(bitRate)) }
        if let suffix = SourceJSON.string(dict["suffix"]) { data["suffix"] = .string(suffix) }
        if let genre = SourceJSON.string(dict["genre"]) { data["genre"] = .string(genre) }
        if let year = SourceJSON.int(dict["year"]) { data["year"] = .number(Double(year)) }
        if let coverArt { data["coverArt"] = .string(coverArt) }

        var replayGain: ReplayGain?
        let rg = SourceJSON.dict(dict["replayGain"])
        if !rg.isEmpty {
            replayGain = ReplayGain(
                trackGainDb: SourceJSON.double(rg["trackGain"]),
                trackPeak: SourceJSON.double(rg["trackPeak"]),
                albumGainDb: SourceJSON.double(rg["albumGain"]),
                albumPeak: SourceJSON.double(rg["albumPeak"])
            )
        }

        var song = Song(
            source: self.id, id: id, title: title,
            artists: [ArtistRef(id: artistID, name: artistName)],
            album: AlbumRef(id: albumID, name: albumName, coverUrl: coverUrl),
            durationMs: durationSec > 0 ? Int(durationSec * 1000) : nil,
            coverUrl: coverUrl,
            data: data
        )
        song.replayGain = replayGain
        return song
    }

    private func mapAlbumRef(_ dict: [String: Any], config: NavidromeClient.Config) -> AlbumRef? {
        guard let id = SourceJSON.string(dict["id"]) else { return nil }
        let name = SourceJSON.string(dict["name"]) ?? SourceJSON.string(dict["title"]) ?? id
        let coverArt = SourceJSON.string(dict["coverArt"])
        let coverUrl = coverArt.map { client.coverArtURL(config: config, coverArtID: $0, size: 600).absoluteString }
        return AlbumRef(id: id, name: name, coverUrl: coverUrl)
    }

    private func mapStructuredLyric(_ dict: [String: Any]) -> LyricData? {
        let linesRaw = SourceJSON.array(dict["line"])
        var lines: [LyricLine] = []
        for line in linesRaw {
            let l = SourceJSON.dict(line)
            let text = SourceJSON.string(l["text"]) ?? ""
            let start = SourceJSON.double(l["start"]) ?? 0
            let end = SourceJSON.double(l["end"]) ?? start
            let word = LyricWord(text: text, startTime: start, endTime: end)
            lines.append(LyricLine(words: [word], startTime: start, endTime: end, fullText: text))
        }
        guard !lines.isEmpty else { return nil }
        return LyricData(lines: lines, providerSource: self.id)
    }
}
