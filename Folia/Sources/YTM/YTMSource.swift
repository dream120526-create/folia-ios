import Foundation
import WebKit

/// YouTube Music 音源（id="ytm"）。InnerTube WEB_REMIX 内部 API；搜索 / 目录 / 播放流（itag 映射）/
/// 歌词 / 歌单；登录走网页 Cookie 会话（Keychain）。无 poToken/播放器解密时直链可能被拒，
/// 该限制在报告中如实记录。
final class YTMSource: AudioSource {
    let id = "ytm"
    let displayName = "YouTube Music"
    let markGlyph = "Y"
    let markColorHex = "#FF0000"
    let capabilities: SourceCapabilities = [.search, .songs, .playbackAudio, .lyrics, .auth, .library, .catalog, .recommendations, .mutations]
    let supportedQualities: [AudioQuality] = [.low128, .high320, .lossless]

    var availability: SourceAvailability {
        let cookie = YTMSession.load()?.cookie ?? ""
        return cookie.isEmpty ? .needsConfiguration("请在设置中粘贴 YouTube Music Cookie") : .ready
    }

    private let client: YTMClient
    private var likedIds: Set<String> = []

    init(client: YTMClient = YTMClient()) {
        self.client = client
    }

    // MARK: 账号

    var currentAccount: UserAccount? { YTMSession.load()?.account }
    var authMethods: [AuthMethod] { [.webCookie] }

    func startQRLogin() async throws -> QRLoginSession {
        YTMWebLoginSession(source: self)
    }

    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        throw SourceError(.notAvailable, "YouTube Music 不支持账号密码登录")
    }

    func login(cookie: String) async throws -> UserAccount {
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SourceError(.invalidResponse, "Cookie 为空") }
        // 先用待验证 Cookie 调账号接口，校验通过才落 Keychain；失败不污染已存会话。
        let account = try await accountFromServer(cookie: trimmed)
        let session = YTMSession(cookie: trimmed, account: account)
        session.save()
        return account
    }

    func logout() async {
        YTMSession.clear()
        likedIds.removeAll()
        client.clearSession()
        // Google/YouTube 登录 Cookie 存在持久化 WKWebsiteDataStore.default()，不清会直接自动登录回旧账号。
        await WebSessionCleaner.clear(domains: WebSessionCleaner.youtubeMusicDomains, store: .default())
    }

    private func accountFromServer(cookie: String? = nil) async throws -> UserAccount {
        let json = try await client.accountsList(cookie: cookie)
        var accountName = ""
        var accountId = ""
        var gaiaId = ""
        YTMParse.walk(json) { renderer, key in
            if key == "accountItem" || key == "account" {
                if accountId.isEmpty {
                    let cid = YTMJSON.string(renderer["channelId"])
                    if !cid.isEmpty { accountId = cid }
                }
            }
            if key == "accountName", accountName.isEmpty {
                let nameObj = YTMJSON.object(renderer[key])
                let runText: String = {
                    guard let first = YTMJSON.array(nameObj["runs"]).first else { return "" }
                    return YTMJSON.string(YTMJSON.object(first)["text"])
                }()
                let resolved = runText.isEmpty ? YTMJSON.string(nameObj["simpleText"]) : runText
                if !resolved.isEmpty { accountName = resolved }
            }
            // 真实 accounts_list 的账号 id 在 selectActiveIdentityEndpoint → supportedTokens[]
            // → accountStateToken → obfuscatedGaiaId（不一定带 channelId）。
            if key == "obfuscatedGaiaId", gaiaId.isEmpty {
                let value = YTMJSON.string(renderer[key])
                if !value.isEmpty { gaiaId = value }
            }
        }
        if accountId.isEmpty { accountId = gaiaId }
        guard !accountId.isEmpty else { throw SourceError(.authRequired, "YouTube Music 会话无效") }
        return UserAccount(id: accountId, nickname: accountName.isEmpty ? "YouTube Music" : accountName)
    }

    // MARK: 搜索 / 详情

    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let json = try await client.search(query: keyword)
        let songs = YTMParse.collectSongs(in: json)
        let start = min(max(0, page) * pageSize, songs.count)
        let slice = Array(songs[start..<min(start + pageSize, songs.count)])
        return SearchPage(songs: slice, total: songs.count, hasMore: start + pageSize < songs.count)
    }

    func song(id: String) async throws -> Song? {
        guard !id.isEmpty else { return nil }
        let json = try await client.player(videoId: id)
        let details = YTMJSON.object(json["videoDetails"])
        let title = YTMJSON.string(details["title"])
        guard !title.isEmpty else { return nil }
        let author = YTMJSON.string(details["author"])
        let artist = ArtistRef(id: YTMJSON.string(details["channelId"]), name: author)
        let lengthSec = YTMJSON.int(details["lengthSeconds"])
        var song = Song(source: "ytm", id: id, title: title, artists: [artist],
                        album: nil, durationMs: lengthSec.map { $0 * 1000 },
                        lyricIds: ["ytm": id], data: ["videoId": .string(id)])
        song.publicId = id
        return song
    }

    // MARK: 播放流

    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        let json = try await client.player(videoId: song.id)
        let formats = YTMParse.formats(from: json)
        guard !formats.isEmpty else {
            throw SourceError(.notAvailable, "YouTube Music 未返回可播放格式（可能需要 poToken 或会员）")
        }
        let audioOnly = formats.filter { $0.audioOnly }
        var pool = audioOnly.isEmpty ? formats : audioOnly
        // AVFoundation 在 iOS 上解不了 WebM/Opus：只挑 m4a/aac（audio/mp4）格式；没有就如实报不可播。
        let mp4 = pool.filter { $0.mimeType.lowercased().hasPrefix("audio/mp4") }
        if !mp4.isEmpty {
            pool = mp4
        } else if !pool.isEmpty {
            throw SourceError(.notAvailable, "YouTube Music 只返回了 iOS 无法解码的格式（WebM/Opus）；该曲在 iOS 上不可播")
        }
        let selected: YTMParse.YTMFormat?
        switch quality {
        case .low128: selected = pool.min(by: { $0.bitrate < $1.bitrate })
        case .high320, .lossless, .hires, .dolby: selected = pool.max(by: { $0.bitrate < $1.bitrate })
        }
        guard let format = selected, let url = URL(string: format.url) else {
            throw SourceError(.notAvailable, "YouTube Music 未选出可播放格式")
        }
        let audioQuality: AudioQuality
        switch quality {
        case .low128: audioQuality = .low128
        case .high320: audioQuality = .high320
        case .lossless, .hires, .dolby: audioQuality = .lossless
        }
        var headers: [String: String] = ["Referer": "https://music.youtube.com/"]
        if let cookie = YTMSession.load()?.cookie, !cookie.isEmpty { headers["Cookie"] = cookie }
        return AudioStream(url: url, quality: audioQuality,
                           bitrateKbps: format.bitrate > 0 ? format.bitrate / 1000 : nil,
                           mimeType: format.mimeType.isEmpty ? nil : format.mimeType,
                           headers: headers)
    }

    // MARK: 歌词

    func lyrics(for song: Song) async throws -> LyricData? {
        let nextJson = try await client.next(videoId: song.id)
        guard let browseId = YTMParse.lyricsBrowseId(from: nextJson) else { return nil }
        let page = try await client.browse(browseId: browseId)
        guard let raw = YTMParse.lrcFromLyricsPage(page), !raw.isEmpty else { return nil }
        return LyricTextParser().parse(raw)
    }

    // MARK: 目录 / 收藏 / 歌单 / 专辑 / 日推

    func favoriteSongs() async throws -> [Song] {
        let json = try await client.browse(browseId: "FEmusic_liked_playlist")
        let songs = YTMParse.collectSongs(in: json)
        likedIds = Set(songs.map(\.id))
        return songs
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        let json = try await client.browse(browseId: "FEmusic_liked_playlists")
        return YTMParse.collectionCards(in: json)
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        let browseId = id.hasPrefix("VL") ? id : "VL" + id
        let json = try await client.browse(browseId: browseId)
        let songs = YTMParse.collectSongs(in: json)
        let cards = YTMParse.collectionCards(in: json)
        let summary = cards.first ?? PlaylistSummary(source: "ytm", id: browseId, name: "歌单")
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func album(id: String) async throws -> PlaylistDetail {
        let json = try await client.browse(browseId: id)
        let songs = YTMParse.collectSongs(in: json)
        let cards = YTMParse.collectionCards(in: json)
        let summary = cards.first ?? PlaylistSummary(source: "ytm", id: id, name: "专辑")
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func artistTopSongs(id: String) async throws -> [Song] {
        let json = try await client.browse(browseId: id)
        return YTMParse.collectSongs(in: json)
    }

    func dailyRecommendations() async throws -> [Song] {
        let json = try await client.browse(browseId: "FEmusic_home")
        return YTMParse.collectSongs(in: json)
    }

    // MARK: 红心 / 歌单改动

    func setLiked(song: Song, liked: Bool) async throws {
        let status = liked ? "LIKE" : "INDIFFERENT"
        _ = try await client.request(endpoint: "like", extra: ["videoId": song.id, "status": status])
        if liked { likedIds.insert(song.id) } else { likedIds.remove(song.id) }
    }

    func isLiked(song: Song) async throws -> Bool {
        if likedIds.contains(song.id) { return true }
        let _ = try await favoriteSongs()
        return likedIds.contains(song.id)
    }

    func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        let videoIds = songs.map(\.id)
        guard !videoIds.isEmpty else { throw SourceError(.invalidResponse, "曲目 id 为空") }
        _ = try await client.request(endpoint: "playlist/modify",
                                     extra: ["playlistId": id, "videoIds": videoIds])
    }

    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        guard !songIds.isEmpty else { throw SourceError(.invalidResponse, "曲目 id 为空") }
        _ = try await client.request(endpoint: "playlist/modify",
                                     extra: ["playlistId": id, "removedVideoIds": songIds])
    }

    func createPlaylist(name: String) async throws -> PlaylistSummary {
        throw SourceError(.notAvailable, "YouTube Music 暂不支持在客户端内新建歌单")
    }
}

// MARK: - 网页登录会话（可见 WKWebView 完成 Google 登录后读取 Cookie）

final class YTMWebLoginSession: QRLoginSession {
    let qrPayload: String
    private let source: YTMSource
    private var continuation: CheckedContinuation<QRLoginState, Error>?
    private var finished = false
    private var completing = false

    init(source: YTMSource) {
        self.source = source
        self.qrPayload = "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F"
    }

    func poll() async throws -> QRLoginState {
        if finished { return .expired }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    /// 从持久化 data store 读取 youtube.com 登录 Cookie，拼 Cookie 头交 YTMSource.login(cookie:)。
    /// 登录凭据只进 Keychain，不进日志/错误文案。
    func complete() async throws {
        guard !completing, !finished else { return }
        completing = true
        defer { completing = false }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        // SAPISID 等 Google 登录 Cookie 属于 .google.com 域，只筛 youtube.com 会漏掉它们。
        let relevant = cookies.filter {
            let domain = $0.domain.lowercased()
            return domain.contains("youtube.com") || domain.contains("google.com")
        }
        let authNames: Set<String> = [
            "SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID", "APISID",
            "SID", "HSID", "SSID", "__Secure-1PSID", "__Secure-3PSID",
            "__Secure-1PSIDTS", "__Secure-3PSIDTS", "LOGIN_INFO", "PAGE_ID", "SIDCC",
        ]
        guard relevant.contains(where: { authNames.contains($0.name) && !$0.value.isEmpty }) else {
            throw SourceError(.authRequired, "未检测到 YouTube 登录 Cookie，请完成登录后再点完成")
        }
        var byName: [String: String] = [:]
        // 同名 Cookie 优先保留 youtube.com 域（更具体），其余用 google.com 兜底。
        let sortedCookies = relevant.sorted { $0.domain.contains("youtube.com") && !$1.domain.contains("youtube.com") }
        for cookie in sortedCookies where authNames.contains(cookie.name) && !cookie.value.isEmpty {
            byName[cookie.name] = cookie.value
        }
        let header = byName.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ")
        let account = try await source.login(cookie: header)
        finish(.confirmed(account))
    }

    func cancel() { finish(.expired) }

    private func finish(_ state: QRLoginState) {
        finished = true
        continuation?.resume(returning: state)
        continuation = nil
    }
}
