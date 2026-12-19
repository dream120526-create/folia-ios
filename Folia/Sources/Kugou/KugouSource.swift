import Foundation

// MARK: - 酷狗音源（id="kugou"）
// 直连网关 + 匿名搜索兜底；歌曲 id=大写 hash，lyricIds["kugou"]=hash。

public final class KugouAudioSource: AudioSource, @unchecked Sendable {

    public static let shared = KugouAudioSource()

    private let client: KugouClient
    /// 近期结果缓存（按 hash），供 song(id:) 回查。
    private var recent: [String: Song] = [:]
    private let lock = NSLock()

    public init(client: KugouClient = KugouClient()) {
        self.client = client
    }

    public var id: String { "kugou" }
    public var displayName: String { "酷狗音乐" }
    public var markGlyph: String { "K" }
    public var markColorHex: String { "#2B6CB0" }
    public var availability: SourceAvailability {
        (KugouClient.storedToken ?? "").isEmpty || (KugouClient.storedUserID ?? "").isEmpty
            ? .needsConfiguration("请在设置中登录酷狗音乐") : .ready
    }
    public var capabilities: SourceCapabilities {
        [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog, .recommendations, .covers]
    }
    public var supportedQualities: [AudioQuality] { [.low128, .high320, .lossless] }

    public var currentAccount: UserAccount? { KugouClient.currentAccount }
    public var authMethods: [AuthMethod] { [.qrCode, .webCookie] }

    // MARK: auth@1

    public func startQRLogin() async throws -> QRLoginSession {
        try await KugouQRLoginSession.begin(client: client)
    }

    public func login(cookie: String) async throws -> UserAccount {
        let entries = cookie.split(separator: ";").compactMap { entry -> (String, String)? in
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (parts[0].trimmingCharacters(in: .whitespaces), parts[1].trimmingCharacters(in: .whitespaces))
        }
        var token: String?, userid: String?, dfid: String?
        for (k, v) in entries {
            switch k.lowercased() {
            case "token", "t": token = v
            case "userid", "uid": userid = v
            case "dfid": dfid = v
            default: break
            }
        }
        guard let token, !token.isEmpty, let userid, !userid.isEmpty, userid != "0" else {
            throw SourceError(.authRequired, "Cookie 缺少有效的 token / userid，请确认已登录酷狗网页版")
        }
        let account = UserAccount(id: userid, nickname: userid)
        KugouClient.saveSession(cookie: cookie, token: token, userid: userid, dfid: dfid, account: account)
        return account
    }

    public func logout() async {
        KugouClient.clearSession()
        HTTPPool.session("kugou").clearCookies()
        clearRecentCache()
    }

    private func clearRecentCache() {
        lock.lock()
        recent.removeAll()
        lock.unlock()
    }

    // MARK: search@1 / songs@1

    public func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let root = try await client.search(keyword: keyword, page: page, pagesize: pageSize)
        let songs = KugouModels.extractSongs(root).compactMap { KugouModels.mapSong($0) }
        cache(songs)
        return SearchPage(songs: songs, total: songs.count, hasMore: songs.count == pageSize)
    }

    public func song(id: String) async throws -> Song? {
        lock.lock(); defer { lock.unlock() }
        return recent[id]
    }

    // MARK: playback.audio@1

    public func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        let hash = song.data?["hash"]?.stringValue ?? song.id
        let albumAudioID = song.data?["albumAudioId"]?.stringValue
        let albumID = song.data?["albumId"]?.stringValue
        let root = try await client.playURL(hash: hash, quality: quality, albumAudioID: albumAudioID, albumID: albumID)
        var urlString = Self.extractAudioURL(root)
        if urlString == nil {
            let legacy = try await client.legacyPlayInfo(hash: hash)
            urlString = Self.extractAudioURL(legacy)
        }
        guard let urlString, let url = URL(string: urlString) else {
            throw SourceError(.vipRequired, "该曲目在酷狗不可直接播放（会员/版权限制）")
        }
        let secure = Self.secureURL(url)
        return AudioStream(url: secure, quality: quality, headers: ["Referer": "https://www.kugou.com/"])
    }

    private static func extractAudioURL(_ root: Any?) -> String? {
        let d = SourceJSON.dict(root)
        let data = SourceJSON.dict(d["data"])
        let candidates = [
            data["url"], data["audio_url"], data["play_url"], data["songUrl"],
            d["url"], d["audio_url"], d["play_url"],
        ]
        for candidate in candidates {
            if let s = SourceJSON.string(candidate), URL(string: s) != nil { return s }
        }
        if let urls = data["urls"] as? [Any] {
            for url in urls { if let s = SourceJSON.string(url), URL(string: s) != nil { return s } }
        }
        return nil
    }

    private static func secureURL(_ url: URL) -> URL {
        guard url.scheme == "http", url.host?.hasPrefix("fs.") == true,
              url.host?.hasSuffix(".kugou.com") == true,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = "https"
        return components.url ?? url
    }

    // MARK: lyrics@1

    public func lyrics(for song: Song) async throws -> LyricData? {
        let hash = song.data?["hash"]?.stringValue ?? song.id
        let albumAudioID = song.data?["albumAudioId"]?.stringValue
        let duration = song.durationMs ?? 0
        let keyword = song.title
        let searchRoot = try await client.searchLyric(hash: hash, keyword: keyword, duration: duration, albumAudioID: albumAudioID)
        let searchData = SourceJSON.dict(SourceJSON.dict(searchRoot)["data"])
        let candidates = SourceJSON.array(searchData["candidates"] ?? searchData["list"] ?? searchData["info"])
        guard let first = candidates.first else { return nil }
        let candidate = SourceJSON.dict(first)
        let lyricID = SourceJSON.string(candidate["hash"]) ?? SourceJSON.string(candidate["id"]) ?? hash
        let accessKey = SourceJSON.string(candidate["accesskey"])

        let downloadRoot = try await client.lyricDownload(id: lyricID, accessKey: accessKey)
        let downloadData = SourceJSON.dict(SourceJSON.dict(downloadRoot)["data"])
        let content = SourceJSON.string(downloadData["content"])
        let contentType = SourceJSON.int(downloadData["contenttype"]) ?? 1
        guard let content, !content.isEmpty else { return nil }

        let raw: String?
        if contentType == 0 {
            raw = SourceCrypto.krcDecrypt(base64Text: content)
        } else {
            raw = content
        }
        guard let raw, !raw.isEmpty else { return nil }
        return LyricTextParser().parse(raw)
    }

    // MARK: library@1 / catalog@1

    public func userPlaylists() async throws -> [PlaylistSummary] {
        guard let token = KugouClient.storedToken, !token.isEmpty,
              let uid = KugouClient.storedUserID, !uid.isEmpty, uid != "0" else {
            throw SourceError(.authRequired, "酷狗音乐尚未登录")
        }
        let root = try await client.userPlaylists(page: 1, pagesize: 50)
        let data = SourceJSON.dict(SourceJSON.dict(root)["data"])
        let lists = SourceJSON.array(data["list"] ?? data["lists"] ?? data["info"])
        return lists.compactMap { KugouModels.mapPlaylistSummary($0) }
    }

    public func playlist(id: String) async throws -> PlaylistDetail {
        let detailRoot = try await client.playlistDetail(ids: [id])
        let detailData = SourceJSON.dict(SourceJSON.dict(detailRoot)["data"])
        let infoList = SourceJSON.array(detailData["list"] ?? detailData["info"])
        let summary = infoList.first.flatMap { KugouModels.mapPlaylistSummary($0) }
            ?? PlaylistSummary(source: self.id, id: id, name: id)

        let tracksRoot = try await client.playlistTracks(id: id, page: 1, pagesize: 100)
        let songs = KugouModels.extractSongs(tracksRoot).compactMap { KugouModels.mapSong($0) }
        cache(songs)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func favoriteSongs() async throws -> [Song] {
        let playlists = try await userPlaylists()
        guard let liked = playlists.first(where: {
            $0.name.contains("我喜欢") || $0.name.contains("收藏") || $0.name.contains("喜欢")
        }) else { return [] }
        let detail = try await playlist(id: liked.id)
        return detail.songs
    }

    public func dailyRecommendations() async throws -> [Song] {
        let root = try await client.everydayRecommend()
        let songs = KugouModels.extractSongs(root).compactMap { KugouModels.mapSong($0) }
        cache(songs)
        return songs
    }

    public func album(id: String) async throws -> PlaylistDetail {
        let infoRoot = try await client.albumInfo(albumID: id)
        let meta = Self.albumMeta(infoRoot)
        let songsRoot = try await client.albumSongs(albumID: id, page: 1, pagesize: 100)
        let songs = KugouModels.extractSongs(songsRoot).compactMap { KugouModels.mapSong($0) }
        cache(songs)
        let summary = PlaylistSummary(
            source: self.id, id: id,
            name: meta.name.isEmpty ? id : meta.name,
            coverUrl: meta.cover, trackCount: songs.count, creator: meta.artist
        )
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func artistTopSongs(id: String) async throws -> [Song] {
        let root = try await client.artistSongs(singerID: id, page: 1, pagesize: 100)
        let songs = KugouModels.extractSongs(root).compactMap { KugouModels.mapSong($0) }
        cache(songs)
        return songs
    }

    // MARK: mutations@1

    public func setLiked(song: Song, liked: Bool) async throws {
        // 酷狗红心走收藏歌单改动接口；上游删除/收藏包裹 playlist AES + RSA，本轮未移植（见报告 §4.x）。
        throw SourceError(.notAvailable, "酷狗红心需登录态与加密包裹，当前版本未开放")
    }

    public func isLiked(song: Song) async throws -> Bool { false }

    public func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        let tracks: [[String: Any]] = songs.compactMap { song in
            let hash = song.data?["hash"]?.stringValue ?? song.id
            guard !hash.isEmpty else { return nil }
            return [
                "number": 1, "name": song.title, "hash": hash,
                "size": 0, "sort": 0, "timelen": 0, "bitrate": 0,
                "album_id": 0, "mixsongid": 0,
            ]
        }
        guard !tracks.isEmpty else {
            throw SourceError(.invalidResponse, "待加入歌单的曲目缺少 hash")
        }
        _ = try await client.addSongs(playlistID: id, tracks: tracks)
    }

    public func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        // 上游删歌单曲目走 playlistAesEncrypt + rsaEncrypt2 的加密包裹，本轮未移植（见报告决议）。
        throw SourceError(.notAvailable, "酷狗歌单删歌需 AES+RSA 加密包裹，当前版本未开放")
    }

    public func createPlaylist(name: String) async throws -> PlaylistSummary {
        let root = try await client.createPlaylist(name: name)
        let data = SourceJSON.dict(SourceJSON.dict(root)["data"])
        let listID = SourceJSON.string(data["global_collection_id"])
            ?? SourceJSON.string(data["listid"]) ?? SourceJSON.string(data["id"]) ?? ""
        guard !listID.isEmpty else {
            throw SourceError(.invalidResponse, "酷狗建歌单未返回 listid")
        }
        return PlaylistSummary(source: self.id, id: listID, name: name,
                               trackCount: 0, creator: KugouClient.currentAccount?.id)
    }

    // MARK: covers@1

    public func coverURL(for song: Song, size: Int) -> URL? {
        song.coverUrl.flatMap(URL.init(string:))
    }

    // MARK: 内部

    private func cache(_ songs: [Song]) {
        lock.lock(); defer { lock.unlock() }
        for song in songs { recent[song.id] = song }
    }

    private static func albumMeta(_ root: Any) -> (name: String, cover: String?, artist: String?) {
        let d = SourceJSON.dict(root)
        let info = SourceJSON.dict(d["info"] ?? d["data"])
        let name = SourceJSON.string(info["album_name"]) ?? SourceJSON.string(info["AlbumName"])
            ?? SourceJSON.string(info["albumname"]) ?? ""
        let cover = SourceJSON.string(info["sizable_cover"]) ?? SourceJSON.string(info["cover"])
        let artist = SourceJSON.string(info["author_name"]) ?? SourceJSON.string(info["SingerName"])
        return (name, cover, artist)
    }
}
