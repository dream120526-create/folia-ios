import Foundation

/// 波点音源（id="bodian"）。移植自 Mintcolour/bodian-music-api：Kuwo 协议端点、扫码登录、
/// 搜索/播放流/歌词/歌单/专辑/收藏/日推。凭据与会话存 Keychain。
final class BodianSource: AudioSource {
    let id = "bodian"
    let displayName = "波点音乐"
    let markGlyph = "波"
    let markColorHex = "#FF5A1F"
    let capabilities: SourceCapabilities = [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog, .recommendations, .mutations]
    let supportedQualities: [AudioQuality] = [.low128, .high320, .lossless]
    var availability: SourceAvailability {
        if let stored = BodianSession.load(), stored.user != nil, !stored.uid.isEmpty, !stored.token.isEmpty {
            return .ready
        }
        return .needsConfiguration("请在设置中扫码登录波点音乐")
    }

    private let api: BodianAPI
    private var likedIds: Set<String> = []

    init(api: BodianAPI = BodianAPI()) {
        self.api = api
    }

    // MARK: 账号

    var currentAccount: UserAccount? { BodianSession.load()?.user }
    var authMethods: [AuthMethod] { [.qrCode] }

    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        throw SourceError(.notAvailable, "波点仅支持扫码登录")
    }

    func login(cookie: String) async throws -> UserAccount {
        throw SourceError(.notAvailable, "波点不支持 Cookie 登录")
    }

    func startQRLogin() async throws -> QRLoginSession {
        let key = try await api.qrKey()
        return BodianQRLoginSession(api: api, key: key)
    }

    func logout() async {
        BodianSession.clear()
        likedIds.removeAll()
        api.clearSession()
    }

    // MARK: 搜索 / 详情

    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let offset = max(0, page) * pageSize
        let data = try await api.search(query: keyword, offset: offset, limit: pageSize)
        let rawSongs = BodianJSON.array(data["resultList"])
        let songs = rawSongs.compactMap { Self.song(fromRaw: $0) }
        let total = BodianJSON.int(data["total"])
        return SearchPage(songs: songs, total: total, hasMore: (total ?? songs.count) > songs.count)
    }

    func song(id: String) async throws -> Song? {
        guard !id.isEmpty else { return nil }
        let raw = try await api.songDetail(id: id)
        return Self.song(fromRaw: raw)
    }

    // MARK: 播放流

    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        let qualityKey: String
        switch quality {
        case .low128: qualityKey = "standard"
        case .high320: qualityKey = "high"
        case .lossless, .hires, .dolby: qualityKey = "lossless"
        }
        let freeSign = song.data?["freeSign"]?.stringValue ?? ""
        let audio = try await api.audio(id: song.id, quality: qualityKey, freeSign: freeSign)
        let audioQuality: AudioQuality
        switch audio.quality {
        case "high": audioQuality = .high320
        case "lossless": audioQuality = .lossless
        default: audioQuality = .low128
        }
        guard let url = URL(string: audio.url) else {
            throw SourceError(.invalidResponse, "波点返回了无效的音频地址")
        }
        return AudioStream(url: url, quality: audioQuality,
                           headers: ["Referer": "https://bd-api.kuwo.cn/"])
    }

    // MARK: 歌词

    func lyrics(for song: Song) async throws -> LyricData? {
        guard let raw = try await api.lyrics(id: song.id), !raw.isEmpty else { return nil }
        let timed = BodianCrypto.decodeWordTiming(raw) ?? BodianCrypto.plainLyrics(raw)
        return LyricTextParser().parse(timed)
    }

    // MARK: 收藏 / 歌单 / 专辑 / 日推

    func favoriteSongs() async throws -> [Song] {
        let data = try await api.likedSongs(offset: 0, limit: 500)
        let songs = BodianJSON.array(data["list"]).compactMap { Self.song(fromRaw: $0) }
        likedIds = Set(songs.map(\.id))
        return songs
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        let raw = try await api.userPlaylists()
        return raw.compactMap { Self.collection(fromRaw: $0, fallbackType: .playlist) }
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        let detail = try await api.playlistDetail(id: id, source: 4)
        let source = BodianJSON.int(detail["sourceType"]) ?? 4
        let tracksData = try await api.playlistTracks(id: id, source: source, offset: 0, limit: 1000)
        let songs = BodianJSON.array(tracksData["list"]).compactMap { Self.song(fromRaw: $0) }
        let summary = Self.collection(fromRaw: detail, fallbackType: .playlist)
        return PlaylistDetail(summary: summary, songs: songs,
                              description: BodianJSON.string(detail["description"]).isEmpty ? nil : BodianJSON.string(detail["description"]))
    }

    func album(id: String) async throws -> PlaylistDetail {
        let detail = try await api.albumDetail(id: id)
        let tracksData = try await api.albumTracks(id: id, offset: 0, limit: 1000)
        let songs = BodianJSON.array(tracksData["resultList"]).compactMap { Self.song(fromRaw: $0) }
        let summary = Self.collection(fromRaw: detail, fallbackType: .album)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func artistTopSongs(id: String) async throws -> [Song] {
        let data = try await api.artistSongs(id: id, offset: 0, limit: 100)
        return BodianJSON.array(data["resultList"]).compactMap { Self.song(fromRaw: $0) }
    }

    func dailyRecommendations() async throws -> [Song] {
        let data = try await api.personalFm()
        return BodianJSON.array(data["list"]).compactMap { Self.song(fromRaw: $0) }
    }

    // MARK: 红心 / 歌单改动

    func setLiked(song: Song, liked: Bool) async throws {
        try await api.likeSong(id: song.id, liked: liked)
        if liked { likedIds.insert(song.id) } else { likedIds.remove(song.id) }
    }

    func isLiked(song: Song) async throws -> Bool {
        if likedIds.contains(song.id) { return true }
        let _ = try await favoriteSongs()
        return likedIds.contains(song.id)
    }

    func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        let trackIds = songs.compactMap { Int($0.id) }
        guard !trackIds.isEmpty else { throw SourceError(.invalidResponse, "波点歌单曲目 id 无效") }
        try await api.playlistTracksAdd(playlistId: id, trackIds: trackIds)
    }

    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        let trackIds = songIds.compactMap { Int($0) }
        guard !trackIds.isEmpty else { throw SourceError(.invalidResponse, "波点歌单曲目 id 无效") }
        try await api.playlistTracksDelete(playlistId: id, trackIds: trackIds)
    }

    func createPlaylist(name: String) async throws -> PlaylistSummary {
        throw SourceError(.notAvailable, "波点暂不支持在客户端内新建歌单")
    }

    // MARK: 归一化

    private static func cover(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("http://"), value.contains(".kuwo.cn/") {
            return "https://" + value.dropFirst("http://".count)
        }
        return value
    }

    static func song(fromRaw raw: Any) -> Song? {
        let item = BodianJSON.object(raw)
        let id = BodianJSON.string(item["id"])
        guard !id.isEmpty else { return nil }
        let title = BodianJSON.string(item["songName"]).isEmpty ? BodianJSON.string(item["name"]) : BodianJSON.string(item["songName"])
        let artists: [ArtistRef]
        if let list = item["artists"] as? [Any], !list.isEmpty {
            artists = list.map { a in
                let d = BodianJSON.object(a)
                return ArtistRef(id: BodianJSON.string(d["id"]), name: BodianJSON.string(d["name"]))
            }
        } else {
            artists = [ArtistRef(id: BodianJSON.string(item["artistId"]), name: BodianJSON.string(item["artist"]))]
        }
        let albumId = BodianJSON.string(item["albumId"])
        let albumName = BodianJSON.string(item["album"])
        let albumPic = cover(BodianJSON.string(item["albumPic"]))
        let durationMs = BodianJSON.int(item["duration"]).map { $0 * 1000 }
        var data: [String: JSONValue] = [:]
        let freeSign = BodianJSON.string(item["freeSign"])
        let fsig = BodianJSON.string(item["fsig"])
        if !freeSign.isEmpty { data["freeSign"] = .string(freeSign) }
        else if !fsig.isEmpty { data["freeSign"] = .string(fsig) }
        let originalName = BodianJSON.string(item["name"])
        if !originalName.isEmpty, originalName != title { data["originalName"] = .string(originalName) }
        var song = Song(source: "bodian", id: id, title: title, artists: artists,
                        album: AlbumRef(id: albumId, name: albumName, coverUrl: albumPic),
                        durationMs: durationMs, coverUrl: albumPic,
                        lyricIds: ["bodian": id], data: data)
        song.publicId = id
        return song
    }

    private enum CollectionKind { case playlist, album }

    private static func collection(fromRaw raw: Any, fallbackType: CollectionKind) -> PlaylistSummary {
        let item = BodianJSON.object(raw)
        let id = fallbackType == .album
            ? BodianJSON.string(item["albumId"]).isEmpty ? BodianJSON.string(item["id"]) : BodianJSON.string(item["albumId"])
            : BodianJSON.string(item["id"])
        let name = BodianJSON.string(item["name"])
        let pic = cover(BodianJSON.string(item["pic"]).isEmpty ? BodianJSON.string(item["albumPic"]) : BodianJSON.string(item["pic"]))
        let trackCount = BodianJSON.int(item["musicCount"]) ?? BodianJSON.int(item["musicCnt"])
        let creator = BodianJSON.string(item["creatorName"]).isEmpty ? nil : BodianJSON.string(item["creatorName"])
        return PlaylistSummary(source: "bodian", id: id, name: name, coverUrl: pic,
                              trackCount: trackCount, creator: creator)
    }
}

// MARK: - 扫码登录会话

final class BodianQRLoginSession: QRLoginSession {
    let qrPayload: String
    private let api: BodianAPI
    private let key: String
    private var cancelled = false

    init(api: BodianAPI, key: String) {
        self.api = api
        self.key = key
        self.qrPayload = "https://bodian-oia.kuwo.cn/bodian/download.html?pageName=login_pc&pt=3&id=\(key)"
    }

    func poll() async throws -> QRLoginState {
        guard !cancelled else { return .expired }
        let status = try await api.qrStatus(key: key)
        switch status {
        case 1: return .waiting
        case 2: return .expired
        case 3:
            let (token, user) = try await api.qrConfirm(key: key)
            var session = BodianSession(uid: user.id, token: token, user: user)
            session.save()
            return .confirmed(user)
        default: return .waiting
        }
    }

    func cancel() { cancelled = true }
}
