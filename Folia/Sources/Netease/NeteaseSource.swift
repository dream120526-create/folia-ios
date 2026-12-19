import Foundation

/// 网易云音源（id="netease"）。上游已将 netease 标记为 external，iOS 按 NeteaseCloudMusicApi
/// 公开协议自行实现：weapi/eapi 加密、手机号密码（md5）+ 扫码登录、搜索/播放流/歌词/歌单/收藏/红心/日推。
final class NeteaseSource: AudioSource {
    let id = "netease"
    let displayName = "网易云音乐"
    let markGlyph = "网"
    let markColorHex = "#C20C0C"
    let capabilities: SourceCapabilities = [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog, .recommendations, .mutations]
    let supportedQualities: [AudioQuality] = [.low128, .high320, .lossless]
    var availability: SourceAvailability {
        NeteaseSession.load().account != nil ? .ready : .needsConfiguration("请在设置中登录网易云账号")
    }

    private let api: NeteaseAPI
    private var likedIds: Set<String> = []

    init(api: NeteaseAPI = NeteaseAPI()) {
        self.api = api
    }

    // MARK: 账号

    var currentAccount: UserAccount? { NeteaseSession.load().account }
    var authMethods: [AuthMethod] { [.credentials, .qrCode] }

    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        let json = try await api.loginCellphone(phone: username, password: password)
        let account = try Self.account(from: json)
        var session = NeteaseSession.load()
        session.account = account
        session.save()
        return account
    }

    func login(cookie: String) async throws -> UserAccount {
        var session = NeteaseSession.load()
        session.apply(setCookieHeaders: [cookie])
        session.save()
        let json = try await api.accountDetail()
        let account = try Self.account(from: json)
        session.account = account
        session.save()
        return account
    }

    func startQRLogin() async throws -> QRLoginSession {
        let key = try await api.qrUnikey()
        return NeteaseQRLoginSession(api: api, key: key)
    }

    func logout() async {
        NeteaseSession.clear()
        likedIds.removeAll()
        api.clearSession()
    }


    // MARK: 搜索 / 详情

    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let offset = max(0, page) * pageSize
        let result = try await api.search(keyword: keyword, offset: offset, limit: pageSize)
        let rawSongs = NeteaseJSON.array(result["songs"])
        let songs = rawSongs.compactMap { Self.song(fromRaw: $0) }
        let total = NeteaseJSON.int(result["songCount"])
        return SearchPage(songs: songs, total: total, hasMore: (total ?? songs.count) > songs.count)
    }

    func song(id: String) async throws -> Song? {
        guard !id.isEmpty else { return nil }
        let raw = try await api.songDetail(id: id)
        return Self.song(fromRaw: raw)
    }

    // MARK: 播放流

    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        let level = Self.level(for: quality)
        let rawList = try await api.songURLs(ids: [song.id], level: level.level)
        guard let raw = rawList.first else {
            throw SourceError(.notAvailable, "网易云无该歌曲播放流")
        }
        let urlString = NeteaseJSON.string(raw["url"])
        if !urlString.isEmpty, let url = URL(string: urlString) {
            let br = NeteaseJSON.int(raw["br"])
            return AudioStream(
                url: url,
                quality: level.audioQuality,
                bitrateKbps: br,
                mimeType: Self.mimeType(for: NeteaseJSON.string(raw["type"])),
                headers: Self.streamHeaders())
        }
        // 首选档位被服务端下架：降级到标准档；仍无流则如实抛错
        guard level != .standard else {
            let fee = NeteaseJSON.int(raw["fee"])
            if fee == 1 { throw SourceError(.vipRequired, "网易云该歌曲需会员") }
            throw SourceError(.copyrightBlocked, "网易云该歌曲不可播放")
        }
        let fallback = try await api.songURLs(ids: [song.id], level: NeteaseQuality.standard.level)
        guard let rawFb = fallback.first else {
            throw SourceError(.notAvailable, "网易云无该歌曲播放流")
        }
        let fbUrl = NeteaseJSON.string(rawFb["url"])
        guard !fbUrl.isEmpty, let url = URL(string: fbUrl) else {
            throw SourceError(.notAvailable, "网易云无该歌曲播放流")
        }
        return AudioStream(url: url, quality: .low128, bitrateKbps: NeteaseJSON.int(rawFb["br"]),
                           headers: Self.streamHeaders())
    }

    /// 网易云 /song/url 的 type 是 "mp3"/"flac" 这类短名，不是 MIME；iOS 17+ 的
    /// AVURLAssetOverrideMIMETypeKey 会忽略 URL 扩展名和服务器 MIME，传错会直接解不了。
    static func mimeType(for rawType: String) -> String? {
        switch rawType.lowercased() {
        case "mp3": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "m4a", "aac", "mp4": return "audio/mp4"
        case "ogg", "opus": return "audio/ogg"
        case "": return nil
        default: return rawType.contains("/") ? rawType : nil
        }
    }

    // MARK: 歌词

    func lyrics(for song: Song) async throws -> LyricData? {
        let json = try await api.lyrics(id: song.id)
        let lrc = NeteaseJSON.object(json["lrc"])
        let raw = NeteaseJSON.string(lrc["lyric"])
        guard !raw.isEmpty else { return nil }
        return LyricTextParser().parse(raw)
    }

    // MARK: 收藏 / 歌单 / 专辑 / 日推

    func favoriteSongs() async throws -> [Song] {
        let playlists = try await api.userPlaylists(uid: Self.currentUid() ?? "")
        guard let favorite = playlists.first(where: { raw in
            let dict = NeteaseJSON.object(raw)
            return NeteaseJSON.int(dict["special"]) == 1
        }) else { return [] }
        let favoriteId = NeteaseJSON.string(NeteaseJSON.object(favorite)["id"])
        let detail = try await api.playlistDetail(id: favoriteId)
        let tracks = NeteaseJSON.array(detail["tracks"])
        let songs = tracks.compactMap { Self.song(fromRaw: $0) }
        likedIds = Set(songs.map(\.id))
        return songs
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        guard let uid = Self.currentUid() else { throw SourceError(.authRequired, "未登录网易云") }
        let raw = try await api.userPlaylists(uid: uid)
        return raw.compactMap { item in
            let dict = NeteaseJSON.object(item)
            let id = NeteaseJSON.string(dict["id"])
            guard !id.isEmpty else { return nil }
            let cover = NeteaseJSON.string(dict["coverImgUrl"])
            let creator = NeteaseJSON.object(dict["creator"])["nickname"].map { NeteaseJSON.string($0) }
            return PlaylistSummary(source: self.id, id: id, name: NeteaseJSON.string(dict["name"]),
                                   coverUrl: cover.isEmpty ? nil : cover,
                                   trackCount: NeteaseJSON.int(dict["trackCount"]),
                                   creator: creator)
        }
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        let detail = try await api.playlistDetail(id: id)
        let tracks = NeteaseJSON.array(detail["tracks"]).compactMap { Self.song(fromRaw: $0) }
        let cover = NeteaseJSON.string(detail["coverImgUrl"])
        let summary = PlaylistSummary(source: self.id, id: id, name: NeteaseJSON.string(detail["name"]),
                                      coverUrl: cover.isEmpty ? nil : cover,
                                      trackCount: NeteaseJSON.int(detail["trackCount"]),
                                      creator: NeteaseJSON.object(detail["creator"])["nickname"].map { String(describing: $0) })
        return PlaylistDetail(summary: summary, songs: tracks, description: NeteaseJSON.string(detail["description"]).isEmpty ? nil : NeteaseJSON.string(detail["description"]))
    }

    func album(id: String) async throws -> PlaylistDetail {
        let detail = try await api.playlistDetail(id: id)
        let tracks = NeteaseJSON.array(detail["tracks"]).compactMap { Self.song(fromRaw: $0) }
        let cover = NeteaseJSON.string(detail["coverImgUrl"])
        let summary = PlaylistSummary(source: self.id, id: id, name: NeteaseJSON.string(detail["name"]),
                                      coverUrl: cover.isEmpty ? nil : cover,
                                      trackCount: NeteaseJSON.int(detail["trackCount"]))
        return PlaylistDetail(summary: summary, songs: tracks)
    }

    func artistTopSongs(id: String) async throws -> [Song] {
        let json = try await api.artistTopSongs(uid: id)
        return NeteaseJSON.array(json["hotSongs"]).compactMap { Self.song(fromRaw: $0) }
    }

    func dailyRecommendations() async throws -> [Song] {
        let raw = try await api.recommendSongs()
        return raw.compactMap { Self.song(fromRaw: $0) }
    }

    // MARK: 红心

    func setLiked(song: Song, liked: Bool) async throws {
        try await api.setLike(trackId: song.id, liked: liked)
        if liked { likedIds.insert(song.id) } else { likedIds.remove(song.id) }
    }

    func isLiked(song: Song) async throws -> Bool {
        if likedIds.contains(song.id) { return true }
        let _ = try await favoriteSongs()
        return likedIds.contains(song.id)
    }

    // MARK: 归一化

    private static func level(for quality: AudioQuality) -> NeteaseQuality {
        switch quality {
        case .low128: return .standard
        case .high320: return .higher
        case .lossless, .hires, .dolby: return .lossless
        }
    }

    private static func streamHeaders() -> [String: String] {
        var headers: [String: String] = [
            "Referer": "https://music.163.com/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
        ]
        if let cookie = NeteaseSession.load().cookieHeader { headers["Cookie"] = cookie }
        return headers
    }

    static func song(fromRaw raw: Any) -> Song? {
        let dict = NeteaseJSON.object(raw)
        let id = NeteaseJSON.string(dict["id"])
        let title = NeteaseJSON.string(dict["name"])
        guard !id.isEmpty, !title.isEmpty else { return nil }
        let artistList = NeteaseJSON.array(dict["artists"])
        let artists = artistList.map { item -> ArtistRef in
            let a = NeteaseJSON.object(item)
            return ArtistRef(id: NeteaseJSON.string(a["id"]), name: NeteaseJSON.string(a["name"]))
        }
        let albumDict = NeteaseJSON.object(dict["album"])
        let albumId = NeteaseJSON.string(albumDict["id"])
        let albumName = NeteaseJSON.string(albumDict["name"])
        let coverRaw = NeteaseJSON.string(albumDict["picUrl"])
        let cover = coverRaw.isEmpty ? nil : coverRaw + "?param=512y512"
        let durationMs = NeteaseJSON.int(dict["dt"])
        var data: [String: JSONValue] = ["neteaseId": .string(id)]
        if let fee = NeteaseJSON.int(dict["fee"]) { data["fee"] = .number(Double(fee)) }
        var song = Song(source: "netease", id: id, title: title, artists: artists,
                        album: AlbumRef(id: albumId, name: albumName, coverUrl: cover),
                        durationMs: durationMs, coverUrl: cover,
                        lyricIds: ["netease": id], data: data)
        song.publicId = id
        return song
    }

    static func account(from json: [String: Any]) throws -> UserAccount {
        let account = NeteaseJSON.object(json["account"])
        let profile = NeteaseJSON.object(json["profile"])
        let id = NeteaseJSON.string(account["id"]).isEmpty ? NeteaseJSON.string(profile["userId"]) : NeteaseJSON.string(account["id"])
        let nickname = NeteaseJSON.string(account["nickname"]).isEmpty ? NeteaseJSON.string(profile["nickname"]) : NeteaseJSON.string(account["nickname"])
        let avatar = NeteaseJSON.string(profile["avatarUrl"])
        guard !id.isEmpty else { throw SourceError(.invalidResponse, "网易云账号信息缺失") }
        return UserAccount(id: id, nickname: nickname.isEmpty ? "网易云用户" : nickname, avatarUrl: avatar.isEmpty ? nil : avatar)
    }

    private static func currentUid() -> String? {
        NeteaseSession.load().account?.id
    }
}

// MARK: - 扫码登录会话

final class NeteaseQRLoginSession: QRLoginSession {
    let qrPayload: String
    private let api: NeteaseAPI
    private let key: String
    private var cancelled = false

    init(api: NeteaseAPI, key: String) {
        self.api = api
        self.key = key
        self.qrPayload = "https://music.163.com/login?qr=true&unikey=\(key)"
    }

    func poll() async throws -> QRLoginState {
        guard !cancelled else { return .expired }
        let (code, cookie) = try await api.qrLoginPoll(key: key)
        switch code {
        // 公开协议：800 过期 / 801 待扫 / 802 已扫待确认 / 803 授权成功（兼容旧网关的 200）。
        case 200, 803:
            var session = NeteaseSession.load()
            if let cookie { session.apply(setCookieHeaders: [cookie]) }
            // 必须先把 cookie 落盘再调 accountDetail（api 每次请求从 Keychain 重新读会话）。
            session.save()
            let json = try await api.accountDetail()
            let account = try NeteaseSource.account(from: json)
            session = NeteaseSession.load()
            session.account = account
            session.save()
            return .confirmed(account)
        case 801: return .waiting
        case 802: return .scanned
        case 800: return .expired
        default: return .waiting
        }
    }

    func cancel() { cancelled = true }
}
