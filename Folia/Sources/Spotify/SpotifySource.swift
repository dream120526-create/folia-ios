import Foundation

// MARK: - Spotify 音源（pathfinder v2 持久化查询 + spclient + librespot 桥播放）
//
// 公开 Web API 对该登录从第一个请求起一律 429；目录/搜索/资料库/改动走 Spotify 自家应用用的
// 两个无公开文档服务：api-partner.spotify.com/pathfinder/v2/query（持久化查询）与
// spclient.wg.spotify.com（歌词/电台/套餐/建歌单）。查询名与哈希以 bridge 原文为准。
// 播放：Rust librespot 桥只负责取 CDN 地址 + AES-128 密钥；下载/解密在宿主侧（见 SpotifyAudio）。

final class SpotifySource: AudioSource {
    let id = "spotify"
    let displayName = "Spotify"
    let markGlyph = "S"
    let markColorHex = "#1DB954"

    private let client: SpotifyClient

    init(client: SpotifyClient = SpotifyClient()) {
        self.client = client
    }

    var session: SpotifySession? { SpotifySession.load() }

    var capabilities: SourceCapabilities {
        var caps: SourceCapabilities = [.search, .songs, .auth, .library, .catalog,
                                        .mutations, .lyrics, .crossSourceLyrics, .covers]
        if SpotifyAudioResolver.available() { caps.insert(.playbackAudio) }
        return caps
    }

    var availability: SourceAvailability {
        if let session, !session.accessToken.isEmpty || !session.refreshToken.isEmpty { return .ready }
        return .needsConfiguration("请在设置中登录 Spotify")
    }

    var supportedQualities: [AudioQuality] { [.low128, .high320] }

    var authMethods: [AuthMethod] { [.webCookie] }

    var currentAccount: UserAccount? { session?.account }

    // MARK: - 搜索（searchWalks 去重语义照上游 spotifyProvider.ts）

    private final class SearchWalk {
        var songs: [Song] = []
        var seen = Set<String>()
        var asked = 0
        var done = false
    }
    private var walks: [String: SearchWalk] = [:]

    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage {
        let text = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return SearchPage(songs: []) }

        let walk: SearchWalk
        if page == 0 {
            walk = SearchWalk()
            walks[text] = walk
        } else {
            walk = walks[text] ?? { let w = SearchWalk(); walks[text] = w; return w }()
        }

        let limit = min(pageSize, SpotifyConstants.searchRows)
        while !walk.done && walk.songs.count <= page * limit {
            let data = try await client.query(name: "searchTracks", variables: [
                "searchTerm": text,
                "offset": walk.asked,
                "limit": limit,
                "includePreReleases": false,
                "numberOfTopResults": 20,
                "includeAudiobooks": true,
                "includeAuthors": false,
            ])
            let rows = SpotifyJSON.array(
                SpotifyJSON.object(SpotifyJSON.object(data["searchV2"])["tracksV2"])["items"])
            let fresh = rows.compactMap { item -> Song? in
                let row = SpotifyJSON.object(SpotifyJSON.object(item)["item"])["data"]
                guard let song = SpotifyNormalize.songOf(row) else { return nil }
                return walk.seen.insert(song.id).inserted ? song : nil
            }
            walk.songs.append(contentsOf: fresh)
            walk.asked += rows.count
            walk.done = fresh.isEmpty || walk.asked >= SpotifyConstants.searchMaxRows
        }

        let start = page * limit
        let items = Array(walk.songs[start..<min(start + limit, walk.songs.count)])
        return SearchPage(songs: items, total: walk.songs.count, hasMore: !walk.done)
    }

    // MARK: - 歌曲详情

    func song(id: String) async throws -> Song? {
        guard SpotifyConstants.isTrackID(id) else { return nil }
        let uri = SpotifyNormalize.spotifyUri(kind: "track", id: id)
        let data = try await client.query(name: "getTrack", variables: ["uri": uri])
        let track = SpotifyJSON.object(data["trackUnion"])
        let first = SpotifyJSON.array(SpotifyJSON.object(track["firstArtist"])["items"])
        let other = SpotifyJSON.array(SpotifyJSON.object(track["otherArtists"])["items"])
        var row = track
        row["artists"] = ["items": first + other]
        return SpotifyNormalize.songOf(row)
    }

    // MARK: - 资料库 / 收藏

    func favoriteSongs() async throws -> [Song] {
        var offset = 0
        var songs: [Song] = []
        var seen = Set<String>()
        while true {
            let data = try await client.query(name: "fetchLibraryTracks", variables: [
                "offset": offset, "limit": SpotifyConstants.searchRows,
            ])
            let rows = SpotifyJSON.array(
                SpotifyJSON.object(SpotifyJSON.object(SpotifyJSON.object(data["me"])["library"])["tracks"])["items"])
            if rows.isEmpty { break }
            for item in rows {
                let trackNode = SpotifyJSON.object(item)["track"]
                let uri = SpotifyJSON.string(SpotifyJSON.object(trackNode)["_uri"])
                let row = SpotifyJSON.object(trackNode)["data"]
                guard let song = SpotifyNormalize.songOf(row, beside: ["uri": uri]) else { continue }
                if seen.insert(song.id).inserted { songs.append(song) }
            }
            offset += rows.count
            if offset >= SpotifyConstants.searchMaxRows { break }
        }
        return songs
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        var offset = 0
        var rows: [Any?] = []
        while true {
            let data = try await client.query(name: "libraryV3", variables: [
                "filters": ["Playlists"],
                "order": NSNull(),
                "textFilter": "",
                "features": [],
                "limit": SpotifyConstants.searchRows,
                "offset": offset,
                "flatten": true,
                "expandedFolders": [],
                "folderUri": NSNull(),
                "includeFoldersWhenFlattening": true,
            ])
            let items = SpotifyJSON.array(
                SpotifyJSON.object(SpotifyJSON.object(data["me"])["libraryV3"])["items"])
            if items.isEmpty { break }
            rows.append(contentsOf: items.map { SpotifyJSON.object(SpotifyJSON.object($0)["item"])["data"] })
            offset += items.count
            if offset >= SpotifyConstants.searchMaxRows { break }
        }
        let summaries = rows.compactMap(SpotifyNormalize.playlistOf)
        // 我喜欢的：虚拟歌单，封面取最近点赞那首。
        let liked = PlaylistSummary(
            source: "spotify", id: SpotifyNormalize.likedPlaylistID, name: "我喜欢的",
            coverUrl: summaries.first?.coverUrl, trackCount: nil)
        return [liked] + summaries
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        if id == SpotifyNormalize.likedPlaylistID {
            let songs = try await favoriteSongs()
            let summary = PlaylistSummary(
                source: "spotify", id: id, name: "我喜欢的",
                coverUrl: songs.first?.coverUrl, trackCount: songs.count)
            return PlaylistDetail(summary: summary, songs: songs)
        }

        let uri = SpotifyNormalize.spotifyUri(kind: "playlist", id: id)
        var songs: [Song] = []
        var seen = Set<String>()
        var offset = 0
        var header: [String: Any] = [:]
        for _ in 0..<20 {
            let data = try await client.query(name: "fetchPlaylist", variables: [
                "uri": uri, "offset": offset, "limit": SpotifyConstants.searchRows,
                "enableWatchFeedEntrypoint": false,
            ])
            let list = SpotifyJSON.object(data["playlistV2"])
            header = list
            let items = SpotifyJSON.array(SpotifyJSON.object(list["content"])["items"])
            if items.isEmpty { break }
            for item in items {
                let row = SpotifyJSON.object(SpotifyJSON.object(item)["itemV2"])["data"]
                guard let song = SpotifyNormalize.songOf(row) else { continue }
                if seen.insert(song.id).inserted { songs.append(song) }
            }
            offset += items.count
            let total = SpotifyJSON.int(SpotifyJSON.object(list["content"])["totalCount"])
            if let total, offset >= total { break }
        }

        let name = SpotifyJSON.string(header["name"])
        let owner = SpotifyJSON.object(header["ownerV2"])["data"]
        let creator = SpotifyJSON.string(SpotifyJSON.object(owner)["name"])
        let coverSource = SpotifyJSON.array(header["images"]).first
        let cover = coverSource.flatMap { SpotifyNormalize.pictureOf(SpotifyJSON.object($0)["sources"]) }
        let summary = PlaylistSummary(
            source: "spotify", id: id,
            name: name.isEmpty ? "歌单" : name,
            coverUrl: cover, trackCount: songs.count,
            creator: creator.isEmpty ? nil : creator)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    // MARK: - 专辑 / 艺人

    func album(id: String) async throws -> PlaylistDetail {
        let uri = SpotifyNormalize.spotifyUri(kind: "album", id: id)
        var offset = 0
        var songs: [Song] = []
        var seen = Set<String>()
        var header: [String: Any] = [:]
        while true {
            let data = try await client.query(name: "getAlbum", variables: [
                "uri": uri, "locale": "", "offset": offset, "limit": SpotifyConstants.searchRows,
            ])
            let album = SpotifyJSON.object(data["albumUnion"])
            header = album
            let items = SpotifyJSON.array(SpotifyJSON.object(album["tracksV2"])["items"])
            if items.isEmpty { break }
            for item in items {
                let row = SpotifyJSON.object(item)["track"]
                guard let song = SpotifyNormalize.songOf(row, beside: album) else { continue }
                if seen.insert(song.id).inserted { songs.append(song) }
            }
            offset += items.count
            if offset >= SpotifyConstants.searchMaxRows { break }
        }
        let ref = SpotifyNormalize.albumOf(header) ?? AlbumRef(id: id, name: "专辑")
        let summary = PlaylistSummary(
            source: "spotify", id: id, name: ref.name, coverUrl: ref.coverUrl, trackCount: songs.count)
        return PlaylistDetail(summary: summary, songs: songs)
    }

    func artistTopSongs(id: String) async throws -> [Song] {
        let uri = SpotifyNormalize.spotifyUri(kind: "artist", id: id)
        let data = try await client.query(name: "queryArtistOverview", variables: [
            "uri": uri, "locale": "", "preReleaseV2": false,
        ])
        let top = SpotifyJSON.array(
            SpotifyJSON.object(SpotifyJSON.object(SpotifyJSON.object(data["artistUnion"])["discography"])["topTracks"])["items"])
        var songs: [Song] = []
        var seen = Set<String>()
        for item in top {
            let row = SpotifyJSON.object(item)["track"]
            guard let song = SpotifyNormalize.songOf(row) else { continue }
            if seen.insert(song.id).inserted { songs.append(song) }
        }
        return songs
    }

    // MARK: - 日推（browsePage 每日混歌单；未识别到则返回空）

    func dailyRecommendations() async throws -> [Song] {
        let madeForAccount = "spotify:page:0JQ5DAt0tbjZptfcdMSKl3"
        let data = try await client.query(name: "browsePage", variables: [
            "uri": madeForAccount,
            "pagePagination": ["offset": 0, "limit": SpotifyConstants.searchRows],
            "sectionPagination": ["offset": 0, "limit": SpotifyConstants.searchRows],
            "browseEndUserIntegration": "INTEGRATION_WEB_PLAYER",
            "includeEpisodeContentRatingsV2": true,
        ])
        let sections = SpotifyJSON.array(SpotifyJSON.object(data["browse"])["sections"])
        guard let dailyMixPattern = try? NSRegularExpression(pattern: "^37i9dQZF1E3") else { return [] }
        var dailyID: String?
        for section in sections {
            let cards = SpotifyJSON.array(SpotifyJSON.object(SpotifyJSON.object(section)["sectionItems"])["items"])
            for card in cards {
                let cardData = SpotifyJSON.object(SpotifyJSON.object(SpotifyJSON.object(card)["content"])["data"])
                let uri = SpotifyJSON.string(cardData["uri"])
                if let id = SpotifyNormalize.spotifyId(uri: uri, kind: "playlist"),
                   dailyMixPattern.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil {
                    dailyID = id
                    break
                }
            }
            if dailyID != nil { break }
        }
        guard let dailyID else { return [] }
        let detail = try await playlist(id: dailyID)
        return detail.songs
    }

    // MARK: - 收藏 / 红心

    func setLiked(song: Song, liked: Bool) async throws {
        guard SpotifyConstants.isTrackID(song.id) else {
            throw SourceError(.invalidResponse, "无效的 Spotify 曲目 id")
        }
        let uri = SpotifyNormalize.spotifyUri(kind: "track", id: song.id)
        let changeName = liked ? "addToLibrary" : "removeFromLibrary"
        try await client.change(name: changeName, variables: ["libraryItemUris": [uri]])
    }

    func isLiked(song: Song) async throws -> Bool {
        guard SpotifyConstants.isTrackID(song.id) else { return false }
        let uri = SpotifyNormalize.spotifyUri(kind: "track", id: song.id)
        let data = try await client.query(name: "areEntitiesInLibrary", variables: ["uris": [uri]])
        let lookup = SpotifyJSON.array(data["lookup"])
        guard let first = lookup.first else { return false }
        let saved = SpotifyJSON.bool(SpotifyJSON.object(SpotifyJSON.object(first)["data"])["saved"])
        return saved ?? false
    }

    // MARK: - 歌单改动

    /// 改歌单前整份读回：canEditItems 否/读不全/无 uid 行一律拒绝改动（防重复添加或漏删）。
    private func playlistRows(uri: String) async throws -> [String: [String]] {
        var rows: [String: [String]] = [:]
        var offset = 0
        for _ in 0..<20 {
            let data = try await client.query(name: "fetchPlaylist", variables: [
                "uri": uri, "offset": offset, "limit": SpotifyConstants.searchRows,
                "enableWatchFeedEntrypoint": false,
            ])
            let list = SpotifyJSON.object(data["playlistV2"])
            guard !list.isEmpty else {
                throw SourceError(.invalidResponse, "Spotify 未给出整份歌单")
            }
            let canEdit = SpotifyJSON.bool(
                SpotifyJSON.object(list["currentUserCapabilities"])["canEditItems"]) ?? false
            guard canEdit else {
                throw SourceError(.notAvailable, "当前账号不能改这份歌单")
            }
            let items = SpotifyJSON.array(SpotifyJSON.object(list["content"])["items"])
            if items.isEmpty { break }
            for item in items {
                let song = SpotifyJSON.string(
                    SpotifyJSON.object(SpotifyJSON.object(SpotifyJSON.object(item)["itemV2"])["data"])["uri"])
                let uid = SpotifyJSON.string(SpotifyJSON.object(item)["uid"])
                if !song.isEmpty { rows[song, default: []].append(uid) }
            }
            offset += items.count
            let total = SpotifyJSON.int(SpotifyJSON.object(list["content"])["totalCount"])
            if let total, offset >= total { break }
        }
        return rows
    }

    func addSongs(_ songs: [Song], toPlaylist id: String) async throws {
        let uri = SpotifyNormalize.spotifyUri(kind: "playlist", id: id)
        let rows = try await playlistRows(uri: uri)
        let fresh = songs.map { SpotifyNormalize.spotifyUri(kind: "track", id: $0.id) }
            .filter { !rows.keys.contains($0) }
        for start in stride(from: 0, to: fresh.count, by: SpotifyConstants.maxSongsPerChange) {
            let batch = Array(fresh[start..<min(start + SpotifyConstants.maxSongsPerChange, fresh.count)])
            try await client.change(name: "addToPlaylist", variables: [
                "playlistItemUris": batch,
                "playlistUri": uri,
                "newPosition": ["moveType": "BOTTOM_OF_PLAYLIST", "fromUid": NSNull()],
            ])
        }
    }

    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws {
        let uri = SpotifyNormalize.spotifyUri(kind: "playlist", id: id)
        let rows = try await playlistRows(uri: uri)
        var uids: [String] = []
        for songId in songIds {
            let trackURI = SpotifyNormalize.spotifyUri(kind: "track", id: songId)
            uids.append(contentsOf: rows[trackURI] ?? [])
        }
        guard !uids.isEmpty else { return }
        for start in stride(from: 0, to: uids.count, by: SpotifyConstants.maxSongsPerChange) {
            let batch = Array(uids[start..<min(start + SpotifyConstants.maxSongsPerChange, uids.count)])
            try await client.change(name: "removeFromPlaylist", variables: [
                "playlistUri": uri, "uids": batch,
            ])
        }
    }

    func createPlaylist(name: String) async throws -> PlaylistSummary {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= SpotifyConstants.maxNameLength else {
            throw SourceError(.invalidResponse, "无效的 Spotify 歌单名")
        }
        let made = try await client.spclientPOST("/playlist/v2/playlist?format=json", body: [
            "ops": [["kind": "UPDATE_LIST_ATTRIBUTES",
                     "updateListAttributes": ["newAttributes": ["values": ["name": trimmed]]]]],
        ])
        let madeURI = SpotifyJSON.string(made["uri"])
        guard let id = SpotifyNormalize.spotifyId(uri: madeURI, kind: "playlist") else {
            throw SourceError(.invalidResponse, "Spotify 未命名新歌单")
        }
        try await client.change(name: "addItemsToRootlist", variables: ["uris": [madeURI]])
        return PlaylistSummary(source: "spotify", id: id, name: trimmed, trackCount: 0)
    }

    // MARK: - 歌词（color-lyrics，需 app-platform: WebPlayer 头）

    func lyrics(for song: Song) async throws -> LyricData? {
        try await lyricsCore(song: song)
    }

    func lyricsCrossSource(for song: Song) async throws -> LyricData? {
        try await lyricsCore(song: song)
    }

    private func lyricsCore(song: Song) async throws -> LyricData? {
        guard SpotifyConstants.isTrackID(song.id) else { return nil }
        let answer = try? await client.spclientGET(
            "/color-lyrics/v2/track/\(song.id)?format=json&vocalRemoval=false&market=from_token",
            headers: ["app-platform": "WebPlayer"], absent: true)
        guard let answer else { return nil }
        let lyrics = SpotifyJSON.object(answer["lyrics"])
        let rows = SpotifyJSON.array(lyrics["lines"])
        guard !rows.isEmpty else { return nil }
        // 非 LINE_SYNCED 当作没有时间：交跨源匹配，不内作词法解析。
        guard SpotifyJSON.string(lyrics["syncType"]) == "LINE_SYNCED" else { return nil }

        var lines: [LyricLine] = []
        for row in rows {
            let rowObj = SpotifyJSON.object(row)
            let startMs = SpotifyJSON.int(rowObj["startTimeMs"]) ?? 0
            let words = SpotifyJSON.string(rowObj["words"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { continue }
            let seconds = Double(startMs) / 1000
            let word = LyricWord(text: words, startTime: seconds, endTime: seconds)
            lines.append(LyricLine(words: [word], startTime: seconds, endTime: seconds, fullText: words))
        }
        guard !lines.isEmpty else { return nil }
        return LyricData(lines: lines, providerSource: "spotify", providerSongId: song.id)
    }

    // MARK: - 播放流（librespot 桥取址 + 宿主解密）

    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream {
        guard let session else {
            throw SourceError(.authRequired, "未登录 Spotify", httpStatus: 401)
        }
        // 只有本次运行 Spotify 亲口答过免费才拒播；套餐读失败沿用已存值，不把付费记成免费。
        if session.premium == false, session.planKnown {
            throw SourceError(.vipRequired, "Spotify 免费账号不可播放曲目")
        }
        guard SpotifyAudioResolver.available() else {
            throw SpotifyAudioResolver.unavailableError()
        }
        do {
            try await SpotifyAudioResolver.shared.prepare(token: session.accessToken)
        } catch {
            throw error
        }
        let entry = try await SpotifyAudioResolver.shared.resolve(trackId: song.id, quality: quality)
        let bitrate = SpotifyConstants.bitrates[quality] ?? 160
        guard let url = URL(string: "folia-spotify://audio/\(song.id)?quality=\(quality.rawValue)") else {
            throw SourceError(.invalidResponse, "Spotify 音频地址无效")
        }
        return AudioStream(
            url: url,
            quality: quality,
            bitrateKbps: bitrate,
            mimeType: entry.mimeType,
            expiresAt: entry.locatedAt.addingTimeInterval(Double(SpotifyConstants.fileTTLMs) / 1000))
    }

    // MARK: - 登录 / 登出

    func startQRLogin() async throws -> QRLoginSession {
        SpotifyOAuthSession(client: client)
    }

    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount {
        throw SourceError(.notAvailable, "Spotify 走浏览器授权，不接受账号密码表单")
    }

    func login(cookie: String) async throws -> UserAccount {
        throw SourceError(.notAvailable, "Spotify 走浏览器授权，不接受 Cookie 注入")
    }

    func logout() async {
        await SpotifyAudioResolver.shared.release()
        SpotifyAudioLoader.clearSession()
        SpotifySession.clear()
        client.clearSession()
        // OAuth 授权页在 WKWebsiteDataStore.default() 里留有 spotify.com 会话；清掉后重新登录不会自动回填旧账号。
        await WebSessionCleaner.clear(domains: WebSessionCleaner.spotifyDomains, store: .default())
    }

    // MARK: - 封面

    func coverURL(for song: Song, size: Int) -> URL? {
        song.coverUrl.flatMap(URL.init(string:))
    }
}

// MARK: - OAuth PKCE 登录会话（WKWebView 拦截回跳交 code）

/// 授权页由 UI 层 WKWebView 加载 `qrPayload`；拦截到 `http://127.0.0.1:5588/login?code=...&state=...`
/// 后调用 `complete(code:state:)` 校验 state 并换票。本机不用 NWListener。
final class SpotifyOAuthSession: QRLoginSession {
    let qrPayload: String
    let state: String
    private let client: SpotifyClient
    private let verifier: String
    private var continuation: CheckedContinuation<QRLoginState, Error>?
    private var finished = false
    private var completing = false

    init(client: SpotifyClient) {
        self.client = client
        self.verifier = SpotifyPKCE.generateVerifier()
        self.state = UUID().uuidString
        self.qrPayload = client.authorizeURL(state: state, verifier: verifier)?.absoluteString ?? ""
    }

    func poll() async throws -> QRLoginState {
        if finished { return .expired }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    /// WKWebView 拦截到回跳后把授权码与 state 交进来；state 一致才换票并读账号/套餐。
    func complete(code: String, state: String) async throws {
        // 回跳可能被 WKWebView/系统重试触发两次：已成功换票或正在换票时忽略重入，避免用已兑换 code 换票失败覆盖错误态。
        guard !finished, !completing else { return }
        completing = true
        defer { completing = false }
        guard state == self.state else {
            throw SourceError(.authRequired, "Spotify 授权 state 校验失败，请重新登录")
        }
        let session = try await client.exchange(code: code, verifier: verifier)
        let account = try await client.readAccount(token: session.accessToken).account
        finish(.confirmed(account))
    }

    func cancel() { finish(.expired) }

    private func finish(_ state: QRLoginState) {
        finished = true
        continuation?.resume(returning: state)
        continuation = nil
    }
}
