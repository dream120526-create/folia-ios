import Foundation

// MARK: - QQ 音乐音源（id="qq"）
// id 口径：song.id=songmid；publicId=数字 songid；lyricIds["qq"]=songmid；data.songId 留数字 id。

public final class QQAudioSource: AudioSource, @unchecked Sendable {

    public static let shared = QQAudioSource()

    private let client: QQClient
    private var recent: [String: Song] = [:]
    private let lock = NSLock()

    public init(client: QQClient = QQClient()) {
        self.client = client
    }

    public var id: String { "qq" }
    public var displayName: String { "QQ 音乐" }
    public var markGlyph: String { "Q" }
    public var markColorHex: String { "#12B7F5" }
    public var availability: SourceAvailability {
        QQClient.currentAccount != nil && !(Keychain.get(QQKeychain.cookie) ?? "").isEmpty
            ? .ready : .needsConfiguration("请在设置中登录 QQ 音乐")
    }
    public var capabilities: SourceCapabilities {
        [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog,
         .recommendations, .mutations, .covers]
    }
    public var supportedQualities: [AudioQuality] { [.low128, .high320, .lossless] }

    public var currentAccount: UserAccount? { QQClient.currentAccount }
    public var authMethods: [AuthMethod] { [.qrCode, .webCookie] }

    // MARK: auth@1

    public func startQRLogin() async throws -> QRLoginSession {
        try await QQPtlLoginSession.begin()
    }

    public func login(cookie: String) async throws -> UserAccount {
        var uin = ""
        var key = ""
        cookie.split(separator: ";").forEach { entry in
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { return }
            let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch name {
            case "uin", "qqmusic_uin":
                // 网页 Cookie 的 uin 常带 "o" 前缀（o012345），接口参数与账号 id 要纯数字。
                let stripped = value.hasPrefix("o") || value.hasPrefix("O") ? String(value.dropFirst()) : value
                uin = stripped.allSatisfy(\.isNumber) && !stripped.isEmpty ? stripped : value
            case "qm_keyst", "qqmusic_key": key = value
            default: break
            }
        }
        if uin.isEmpty || key.isEmpty {
            throw SourceError(.invalidResponse, "Cookie 缺少 uin / qm_keyst")
        }
        let account = UserAccount(id: uin, nickname: "QQ 用户 \(uin)")
        QQClient.saveSession(cookie: cookie, account: account)
        return account
    }

    public func logout() async {
        QQClient.clearSession()
        HTTPPool.session("qq").clearCookies()
    }

    // MARK: search@1 / songs@1

    public func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let param: [String: Any] = [
            "search_id": String(Int.random(in: 0...1_000_000_000_000_000)),
            "remoteplace": "search.android.keyboard",
            "query": String(keyword.prefix(60)),
            "search_type": 7,
            "num_per_page": pageSize,
            "page_num": page,
            "highlight": 0, "nqc_flag": 0, "page_id": 1, "grp": 1,
        ]
        let data = try await client.call(
            module: "music.search.SearchCgiService", method: "DoSearchForQQMusicLite", param: param
        )
        let body = SourceJSON.dict(data["body"])
        let items = SourceJSON.array(body["item_song"])
        let songs = items.compactMap { QQModels.mapSong($0) }
        cache(songs)
        return SearchPage(songs: songs, total: songs.count, hasMore: songs.count == pageSize)
    }

    public func song(id: String) async throws -> Song? {
        lock.lock(); defer { lock.unlock() }
        if let cached = recent[id] { return cached }
        // 按 songmid 走详情回查。
        let param: [String: Any] = ["song_type": 0, "song_mid": id]
        let data = try await client.call(
            module: "music.pf_song_detail_svr", method: "get_song_detail_yqq", param: param
        )
        guard let track = data["track_info"] else { return nil }
        let song = QQModels.mapSong(track)
        if let song { recent[id] = song }
        return song
    }

    // MARK: playback.audio@1

    public func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        let songMid = QQModels.songMid(of: song)
        let mediaMid = song.data?["mediaMid"]?.stringValue ?? songMid
        let fileType = Self.fileType(quality)
        let filename = "\(fileType.prefix)\(songMid)\(mediaMid)\(fileType.extension)"

        let param: [String: Any] = [
            "filename": [filename], "guid": "", "songmid": [songMid],
            "songtype": [0], "uin": "0", "ctx": 0,
        ]
        let data = try await client.call(
            module: "music.vkey.GetVkey", method: "UrlGetVkey", param: param,
            comm: QQClient.androidComm
        )
        let midURLs = SourceJSON.array(data["midurlinfo"])
        let sip = SourceJSON.array(data["sip"]).compactMap { SourceJSON.string($0) }
        guard let first = midURLs.first else {
            throw SourceError(.invalidResponse, "QQ 未返回播放信息")
        }
        let entry = SourceJSON.dict(first)
        let purl = SourceJSON.string(entry["purl"]) ?? ""
        guard !purl.isEmpty else {
            throw SourceError(.vipRequired, "该曲目在 QQ 需会员/版权限制，无法直接播放")
        }
        let base = sip.first ?? "https://isure.stream.qqmusic.qq.com/"
        let url = URL(string: base + purl)
        guard let url else { throw SourceError(.invalidResponse, "QQ 播放地址无效") }
        return AudioStream(url: url, quality: quality, headers: ["Referer": "https://y.qq.com/"])
    }

    private struct PlaybackFileType { let prefix: String, `extension`: String }
    private static func fileType(_ quality: AudioQuality) -> PlaybackFileType {
        switch quality {
        case .low128: return PlaybackFileType(prefix: "M500", extension: ".mp3")
        case .high320: return PlaybackFileType(prefix: "M800", extension: ".mp3")
        case .lossless: return PlaybackFileType(prefix: "F000", extension: ".flac")
        case .hires: return PlaybackFileType(prefix: "A000", extension: ".ape")
        case .dolby: return PlaybackFileType(prefix: "C400", extension: ".m4a")
        }
    }

    // MARK: lyrics@1

    public func lyrics(for song: Song) async throws -> LyricData? {
        guard let songID = QQModels.numericSongId(of: song), QQModels.songMid(of: song).isEmpty == false else {
            return nil
        }
        let artistsStr = song.artists.map { $0.name }.joined(separator: ", ")
        let param: [String: Any] = [
            "albumName": Self.base64(song.album?.name ?? ""),
            "crypt": 1, "ct": 19, "cv": 2111,
            "interval": min(max((song.durationMs ?? 0) / 1000, 0), 10_000_000),
            "lrc_t": 0, "qrc": 1, "qrc_t": 0, "roma": 1, "roma_t": 0,
            "singerName": Self.base64(artistsStr),
            "songID": songID, "songName": Self.base64(song.title),
            "trans": 1, "trans_t": 0, "type": 0,
        ]
        let data = try await client.call(
            module: "music.musichallSong.PlayLyricInfo", method: "GetPlayLyricInfo", param: param
        )
        let lyricHex = SourceJSON.string(data["lyric"]) ?? ""
        guard !lyricHex.isEmpty else { return nil }
        let raw = SourceCrypto.qrcDecrypt(hex: lyricHex)
        guard let raw, !raw.isEmpty else { return nil }
        return LyricTextParser().parse(raw)
    }

    // MARK: library@1 / catalog@1

    public func userPlaylists() async throws -> [PlaylistSummary] {
        guard let account = currentAccount, !account.id.isEmpty,
              let cookie = Keychain.get(QQKeychain.cookie), !cookie.isEmpty else {
            throw SourceError(.authRequired, "QQ 音乐尚未登录")
        }
        let uin = account.id
        let data = try await client.call(
            module: "music.musicasset.PlaylistBaseRead", method: "GetPlaylistByUin",
            param: ["uin": uin], comm: QQClient.authenticatedComm(for: uin)
        )
        let lists = SourceJSON.array(data["v_playlist"])
        return lists.compactMap { QQModels.mapPlaylistSummary($0) }
    }

    public func playlist(id: String) async throws -> PlaylistDetail {
        let param: [String: Any] = [
            "disstid": Int(id) ?? 0, "userinfo": 1, "tag": 1, "orderlist": 1,
            "song_begin": 0, "song_num": 150, "onlysonglist": 0, "enc_host_uin": "",
        ]
        let data = try await client.call(
            module: "music.srfDissInfo.aiDissInfo", method: "uniform_get_Dissinfo", param: param
        )
        let songs = Self.extractSongs(data)
        cache(songs)
        let dirinfo = SourceJSON.dict(data["dirinfo"])
        let summary = QQModels.mapPlaylistSummary(dirinfo)
            ?? PlaylistSummary(source: self.id, id: id, name: id, trackCount: songs.count)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    public func favoriteSongs() async throws -> [Song] {
        // 「我喜欢」目录 dirId=201；先取自建清单定位 tid，再读曲目。
        let owned = try await userPlaylists()
        let liked = owned.first { $0.name.contains("我喜欢") || $0.name.contains("喜欢") }
        guard let liked else { return [] }
        return try await playlist(id: liked.id).songs
    }

    public func dailyRecommendations() async throws -> [Song] {
        let param: [String: Any] = ["dirid": 202, "optype": 3, "tag": 1, "userinfo": 0, "pic_dpi": 300]
        let data = try await client.call(
            module: "music.srfDissInfo.aiDissInfo", method: "uniform_get_Dissinfo", param: param
        )
        let songs = Self.extractSongs(data)
        cache(songs)
        return songs
    }

    public func album(id: String) async throws -> PlaylistDetail {
        throw SourceError(.notAvailable, "QQ 专辑详情需歌手/专辑 mid 直连，当前版本未开放")
    }

    public func artistTopSongs(id: String) async throws -> [Song] {
        throw SourceError(.notAvailable, "QQ 歌手详情需歌手 mid 直连，当前版本未开放")
    }

    // MARK: mutations@1

    public func setLiked(song: Song, liked: Bool) async throws {
        let uin = try requireLoginUIN()
        guard let songId = QQModels.numericSongId(of: song) else {
            throw SourceError(.invalidResponse, "缺少 QQ 数字 songid")
        }
        let method: String = liked ? "AddSonglist" : "DelSonglist"
        let param: [String: Any] = [
            "dirId": 201,
            "v_songInfo": [["songId": songId, "songType": 0]],
        ]
        _ = try await client.call(
            module: "music.musicasset.PlaylistDetailWrite", method: method, param: param,
            comm: QQClient.authenticatedComm(for: uin)
        )
    }

    public func isLiked(song: Song) async throws -> Bool {
        let uin = try requireLoginUIN()
        let mid = QQModels.songMid(of: song)
        guard !mid.isEmpty else { return false }
        let data = try await client.call(
            module: "music.musicasset.SongFavRead", method: "IsSongFanByMid",
            param: ["v_songMid": [mid]], comm: QQClient.authenticatedComm(for: uin)
        )
        let fan = SourceJSON.dict(data["m_fan"])
        return fan[mid] as? Bool ?? false
    }

    public func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        let uin = try requireLoginUIN()
        let items = songs.compactMap { song -> [String: Any]? in
            guard let songId = QQModels.numericSongId(of: song) else { return nil }
            return ["songId": songId, "songType": 0]
        }
        _ = try await client.call(
            module: "music.musicasset.PlaylistDetailWrite", method: "AddSonglist",
            param: ["dirId": Int(id) ?? 0, "v_songInfo": items],
            comm: QQClient.authenticatedComm(for: uin)
        )
    }

    public func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        let uin = try requireLoginUIN()
        let items = songIds.compactMap { Int($0) }.map { ["songId": $0, "songType": 0] }
        _ = try await client.call(
            module: "music.musicasset.PlaylistDetailWrite", method: "DelSonglist",
            param: ["dirId": Int(id) ?? 0, "v_songInfo": items],
            comm: QQClient.authenticatedComm(for: uin)
        )
    }

    private func requireLoginUIN() throws -> String {
        guard let account = currentAccount, !account.id.isEmpty,
              let cookie = Keychain.get(QQKeychain.cookie), !cookie.isEmpty else {
            throw SourceError(.authRequired, "QQ 音乐尚未登录")
        }
        return account.id
    }

    public func createPlaylist(name: String) async throws -> PlaylistSummary {
        throw SourceError(.notAvailable, "QQ 建歌单需会话写入，当前版本未开放")
    }

    // MARK: covers@1

    public func coverURL(for song: Song, size: Int) -> URL? {
        song.coverUrl.flatMap(URL.init(string:))
    }

    // MARK: 内部

    private static func extractSongs(_ data: [String: Any]) -> [Song] {
        let keys = ["songlist", "song_list", "songList", "songs", "item_song", "list"]
        for key in keys {
            let arr = SourceJSON.array(data[key])
            if !arr.isEmpty {
                return arr.compactMap { QQModels.mapSong($0) }
            }
        }
        return []
    }

    private static func base64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    private func cache(_ songs: [Song]) {
        lock.lock(); defer { lock.unlock() }
        for song in songs { recent[song.id] = song }
    }
}
