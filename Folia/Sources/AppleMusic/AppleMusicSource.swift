import Foundation

// MARK: - Apple Music 音源（id="appleMusic"）
//
// 双通道：
// a) MusicKit 原生通道：运行时 MusicAuthorization 授权后启用，播放走 ApplicationMusicPlayer（签名环境增强）；
// b) WKWebView companion 兜底：隐藏 WebView 加载 music.apple.com/<storefront>/，页内 MusicKit JS 驱动
//    play/pause/resume/seek/setVolume/status，实现 ExternalPlaybackDriving；DRM 在 WebView 内解。
// 目录/资料库/TTML 歌词/红心/歌单改动走 Web API（api.music.apple.com，developer token + music-user-token）。
// Apple DRM 曲目不对外暴露可直接播放的公开直链；audioStream 如实抛 notAvailable。

@MainActor
final class AppleMusicSource: AudioSource {
    let id = "appleMusic"
    let displayName = "Apple Music"
    let markGlyph = "A"
    let markColorHex = "#FA2D48"

    private let api: AppleMusicAPI
    private let kit: AppleMusicKitAdapter
    private var likedIds: Set<String> = []
    private var driver: AppleMusicCompanionDriver?

    init(api: AppleMusicAPI = AppleMusicAPI(), kit: AppleMusicKitAdapter = .shared) {
        self.api = api
        self.kit = kit
        // 网页会话通道：只读目录/资料库/歌单全部走隐藏 companion 页内 MusicKit passthrough，
        // 不依赖从页面抠 developer token（真机上 mk.developerToken 往往取不到，导致所有请求被判「登录已过期」）。
        api.companionTransport = { [weak self] method, path, query, body in
            guard let self else { throw SourceError(.notConfigured, "Apple Music 音源已释放") }
            let driver = self.ensureCompanionDriver()
            return try await driver.webRequest(path: path, query: query, method: method, body: body)
        }
    }

    /// 取/建 companion 驱动（与登录时同一个 WKWebsiteDataStore.default()，共享网页登录 Cookie）。
    private func ensureCompanionDriver() -> AppleMusicCompanionDriver {
        if let driver { return driver }
        let session = AppleMusicSession.load()
        let created = AppleMusicCompanionDriver(storefront: session?.storefront ?? "us")
        driver = created
        return created
    }

    // MARK: 通道判定

    private enum Channel { case musicKit, companion, unconfigured }

    private var channel: Channel {
        if kit.isAuthorized { return .musicKit }
        if let session = AppleMusicSession.load(), !session.storefront.isEmpty { return .companion }
        if AppleMusicSession.load()?.webChannelReady == true { return .companion }
        return .unconfigured
    }

    var capabilities: SourceCapabilities {
        [.search, .songs, .lyrics, .auth, .library, .catalog, .mutations]
    }

    var availability: SourceAvailability {
        switch channel {
        case .musicKit, .companion: return .ready
        case .unconfigured: return .needsConfiguration("授权 MusicKit，或登录 Apple Music 网页会话")
        }
    }

    var supportedQualities: [AudioQuality] { [] }

    // MARK: 账号

    var currentAccount: UserAccount? { AppleMusicSession.load()?.account }
    var authMethods: [AuthMethod] { [.webCookie] }

    /// 网页登录入口（可见 WKWebView 加载；cookie 持久化到 companion 共享数据 store）。
    static let webLoginURL = URL(string: "https://music.apple.com/login")

    func startQRLogin() async throws -> QRLoginSession {
        let session = AppleMusicSession.load()
        let driver = AppleMusicCompanionDriver(storefront: session?.storefront ?? "")
        self.driver = driver
        return AppleMusicCompanionLoginSession(driver: driver)
    }

    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        throw SourceError(.notAvailable, "Apple Music 走网页登录，不接受账号密码表单")
    }

    /// 令牌对注入（Web API 目录/资料库读取用）：`developerToken=x;musicUserToken=y` 或 JSON。
    func login(cookie: String) async throws -> UserAccount {
        let parsed = Self.parseTokenPair(cookie)
        guard let developer = parsed["developerToken"], !developer.isEmpty,
              let userToken = parsed["musicUserToken"], !userToken.isEmpty else {
            throw SourceError(.authRequired, "令牌缺少 developerToken 或 musicUserToken")
        }
        var session = AppleMusicSession(developerToken: developer, musicUserToken: userToken,
                                        storefront: "", account: nil)
        let previous = AppleMusicSession.load()
        // 先把令牌写进 Keychain：api.request 每次都从 AppleMusicSession.load() 取令牌，
        // 若等读完账号再 save，socialProfile/resolveStorefront 必然因「缺少令牌」被误判成登录已过期。
        session.save()
        do {
            session.account = try await api.socialProfile()
            session.storefront = try await api.resolveStorefront()
        } catch {
            // 校验失败（令牌无效等）时回滚，避免留下半登录会话。
            if let previous { previous.save() } else { AppleMusicSession.clear() }
            throw error
        }
        session.save()
        guard let account = session.account else {
            throw SourceError(.invalidResponse, "Apple Music 账号资料缺失")
        }
        return account
    }

    func logout() async {
        let activeDriver = driver
        driver = nil
        await activeDriver?.invalidate()
        AppleMusicSession.clear()
        likedIds.removeAll()
        api.clearSession()
        // 关键：清掉 WKWebsiteDataStore.default() 中 apple.com / icloud.com 的 Cookie 与 LocalStorage/IndexedDB，
        // 否则隐藏 companion 与登录页 WKWebView 仍带旧 Cookie，重开登录页会自动检测为已登录。
        await WebSessionCleaner.clear(domains: WebSessionCleaner.appleMusicDomains, store: .default())
    }

    // MARK: 外部播放路线（companion 驱动；MusicKit 通道由适配器自行出声）

    @MainActor var externalPlayback: ExternalPlaybackDriving? {
        if kit.isAuthorized { return nil }
        if driver == nil, let session = AppleMusicSession.load() {
            driver = AppleMusicCompanionDriver(storefront: session.storefront)
        }
        return driver
    }

    // MARK: 搜索 / 详情

    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let store = try await api.resolveStorefront()
        let offset = max(0, page) * pageSize
        let items = try await api.search(term: keyword, storefront: store, limit: pageSize, offset: offset)
        let songs = items.compactMap { AppleMusicAPI.song(fromItem: $0) }
        return SearchPage(songs: songs, total: songs.count, hasMore: songs.count == pageSize)
    }

    func song(id: String) async throws -> Song? {
        guard !id.isEmpty else { return nil }
        let store = try await api.resolveStorefront()
        guard let item = try await api.song(id: id, storefront: store) else { return nil }
        return AppleMusicAPI.song(fromItem: item)
    }

    // MARK: 播放流（DRM，无公开直链，如实记录）

    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        if channel == .musicKit {
            try await kit.play(catalogId: song.id)
        }
        throw SourceError(.notAvailable,
                          "Apple Music 为 DRM 流，不提供可直接播放的公开直链；companion/MusicKit 通道交应用内播放器")
    }

    // MARK: 歌词

    func lyrics(for song: Song) async throws -> LyricData? {
        let store = try await api.resolveStorefront()
        guard let raw = try await api.lyrics(songId: song.id, storefront: store) else { return nil }
        return LyricTextParser().parse(raw)
    }

    func lyricsCrossSource(for song: Song) async throws -> LyricData? {
        try await lyrics(for: song)
    }

    // MARK: 收藏 / 歌单 / 专辑 / 艺人

    func favoriteSongs() async throws -> [Song] {
        // Apple Music Web API 无独立收藏曲目列表；资料库歌曲即用户收藏池（对齐上游 librarySongs）。
        let items = try await api.librarySongs(limit: 50, offset: 0)
        let songs = items.compactMap { AppleMusicAPI.song(fromItem: $0) }
        likedIds = Set(songs.map(\.id))
        return songs
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        let items = try await api.playlists(limit: 50, offset: 0)
        return items.compactMap { AppleMusicAPI.collection(fromItem: $0) }
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        let items = try await api.playlistTracks(id: id, limit: 100, offset: 0)
        let songs = items.compactMap { AppleMusicAPI.song(fromItem: $0) }
        let summary = PlaylistSummary(source: "appleMusic", id: id, name: "Apple Music 歌单", trackCount: songs.count)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func album(id: String) async throws -> PlaylistDetail {
        let store = try await api.resolveStorefront()
        let items = try await api.albumTracks(id: id, storefront: store, limit: 100, offset: 0)
        let songs = items.compactMap { AppleMusicAPI.song(fromItem: $0) }
        let cover = songs.first?.coverUrl
        let summary = PlaylistSummary(source: "appleMusic", id: id,
                                      name: songs.first?.album?.name ?? "专辑", coverUrl: cover,
                                      trackCount: songs.count)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func artistTopSongs(id: String) async throws -> [Song] {
        let store = try await api.resolveStorefront()
        let items = try await api.artistSongs(id: id, storefront: store, limit: 50, offset: 0)
        return items.compactMap { AppleMusicAPI.song(fromItem: $0) }
    }

    func dailyRecommendations() async throws -> [Song] {
        // 网页 API 不暴露个人电台；companion 通道可后续接 personal station，此处返回空池。
        []
    }

    // MARK: 红心 / 歌单改动

    func setLiked(song: Song, liked: Bool) async throws {
        try await api.setFavorite(songId: song.id, liked: liked)
        if liked { likedIds.insert(song.id) } else { likedIds.remove(song.id) }
    }

    func isLiked(song: Song) async throws -> Bool { likedIds.contains(song.id) }

    func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        guard !songs.isEmpty else { throw SourceError(.invalidResponse, "曲目 id 为空") }
        let data = songs.map { ["id": $0.id, "type": "songs"] }
        _ = try await api.request(method: "POST", path: "/me/library/playlists/\(id)/tracks", body: ["data": data])
    }

    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        guard !songIds.isEmpty else { throw SourceError(.invalidResponse, "曲目 id 为空") }
        let data = songIds.map { ["id": $0, "type": "songs"] }
        _ = try await api.request(method: "DELETE", path: "/me/library/playlists/\(id)/tracks", body: ["data": data])
    }

    func createPlaylist(name: String) async throws -> PlaylistSummary {
        let json = try await api.request(method: "POST", path: "/me/library/playlists",
                                         body: ["attributes": ["name": name]])
        let root = json as? [String: Any]
        let first = (root?["data"] as? [Any])?.first as? [String: Any]
        let id = AppleMusicJSON.string(first?["id"] ?? root?["id"])
        guard !id.isEmpty else { throw SourceError(.invalidResponse, "Apple Music 歌单创建失败") }
        return PlaylistSummary(source: "appleMusic", id: id, name: name)
    }

    // MARK: 封面

    func coverURL(for song: Song, size: Int) -> URL? {
        song.coverUrl.flatMap(URL.init(string:))
    }

    // MARK: 工具

    /// 解析令牌对：支持 `developerToken=x;musicUserToken=y`、头部串或 JSON。
    static func parseTokenPair(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        let segments = raw.split(whereSeparator: { $0 == ";" || $0 == "\n" || $0 == "," })
        for seg in segments {
            let parts = seg.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if key == "musicusertoken" || key == "music-user-token" { out["musicUserToken"] = value }
            else if key == "developertoken" || key == "developer-token" { out["developerToken"] = value }
        }
        if out.isEmpty, let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            out["developerToken"] = dict["developerToken"] as? String ?? ""
            out["musicUserToken"] = dict["musicUserToken"] as? String ?? ""
        }
        return out
    }
}

// MARK: - Companion 网页登录会话（可见 WKWebView 拦截回跳后调 complete）

@MainActor
final class AppleMusicCompanionLoginSession: QRLoginSession {
    let qrPayload: String
    private let driver: AppleMusicCompanionDriver
    private var continuation: CheckedContinuation<QRLoginState, Error>?
    private var finished = false
    private var completing = false

    init(driver: AppleMusicCompanionDriver) {
        self.driver = driver
        self.qrPayload = AppleMusicSource.webLoginURL?.absoluteString ?? "https://music.apple.com/login"
    }

    func poll() async throws -> QRLoginState {
        if finished { return .expired }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    /// 可见 WKWebView 完成 Apple ID 登录后调用：从 companion 页内 MusicKit 读凭据/店铺区/账号并落会话。
    /// 凭据只进 Keychain，不进日志。
    func complete() async throws {
        if finished || completing { return }
        completing = true
        defer { completing = false }

        let tokens = await driver.readTokens()
        let account = try await driver.readAccount()
        let store = try await driver.readStorefront()
        driver.updateStorefront(store)

        var session = AppleMusicSession.load() ?? AppleMusicSession(
            developerToken: "", musicUserToken: "", storefront: store, account: nil)
        if !tokens.developerToken.isEmpty { session.developerToken = tokens.developerToken }
        if !tokens.musicUserToken.isEmpty { session.musicUserToken = tokens.musicUserToken }
        session.storefront = store
        session.account = account
        session.save()

        finish(.confirmed(account))
    }

    func cancel() { finish(.expired) }

    private func finish(_ state: QRLoginState) {
        finished = true
        continuation?.resume(returning: state)
        continuation = nil
    }
}
