import Foundation

// MARK: - Spotify 端点 / 持久化查询哈希 / 限额（对齐上游 spotifyApiBridge.cjs）
// 公开 Web API 对该登录从第一个请求起一律 429；目录/搜索/资料库/改动走 Spotify 自家应用用的两个
// 无公开文档服务：pathfinder v2 持久化查询 + spclient。查询名与哈希以 bridge 原文为准，禁止凭记忆重建。

enum SpotifyConstants {

    // MARK: 端点

    static let authorizeURL = "https://accounts.spotify.com/authorize"
    static let tokenURL = "https://accounts.spotify.com/api/token"
    static let queryURL = "https://api-partner.spotify.com/pathfinder/v2/query"
    static let spclientURL = "https://spclient.wg.spotify.com"

    /// 官方桌面客户端共用身份（开源播放器共用的注册身份，非密钥）。
    static let clientId = "65b708073fc0480ea92a077233ca87bd"
    static let redirectURI = "http://127.0.0.1:5588/login"

    /// 上游 signIn.cjs 里 librespot 的完整 scope 清单。
    static let scopes = [
        "app-remote-control", "playlist-modify", "playlist-modify-private",
        "playlist-modify-public", "playlist-read", "playlist-read-collaborative",
        "playlist-read-private", "streaming", "ugc-image-upload",
        "user-follow-modify", "user-follow-read", "user-library-modify", "user-library-read",
        "user-modify", "user-modify-playback-state", "user-modify-private", "user-personalized",
        "user-read-birthdate", "user-read-currently-playing", "user-read-email",
        "user-read-play-history", "user-read-playback-position", "user-read-playback-state",
        "user-read-private", "user-read-recently-played", "user-top-read",
    ].joined(separator: " ")

    // MARK: 持久化查询（name -> sha256Hash）

    static let queries: [String: String] = [
        "home": "3357ffed7961629ba92b4e0a41514e4d5004a14355c964c23ce442205c9e44a1",
        "homeSection": "d62af2714f2623c923cc9eeca4b9545b4363abaa9188a9e94e2b63b823419a2c",
        "browsePage": "f5c4e6d668f5716464a231c1cc8b22c1cbf6ad68b09929fd7de813a30581298b",
        "queryWhatsNewFeed": "3b53dede3c6054e8b7c962dd280eb6761c5d1c82b06b039f4110d76a62b4966b",
        "profileAttributes": "53bcb064f6cd18c23f752bc324a791194d20df612d8e1239c735144ab0399ced",
        "libraryV3": "390c78e5b951029bad359785e69b07b536a509c581cbcd0aded5e5067f187455",
        "fetchLibraryTracks": "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240",
        "fetchPlaylist": "cd2275433b29f7316176e7b5b5e098ae7744724e1a52d63549c76636b3257749",
        "getAlbum": "b9bfabef66ed756e5e13f68a942deb60bd4125ec1f1be8cc42769dc0259b4b10",
        "queryArtistOverview": "7f86ff63e38c24973a2842b672abe44c910c1973978dc8a4a0cb648edef34527",
        "queryArtistDiscographyAll": "5e07d323febb57b4a56a42abbf781490e58764aa45feb6e3dc0591564fc56599",
        "searchTracks": "bc1ca2fcd0ba1013a0fc88e6cc4f190af501851e3dafd3e1ef85840297694428",
        "getTrack": "612585ae06ba435ad26369870deaae23b5c8800a256cd8a57e08eddc25a37294",
        "areEntitiesInLibrary": "134337999233cc6fdd6b1e6dbf94841409f04a946c5c7b744b09ba0dfe5a85ed",
    ]

    // MARK: 改动（name -> sha256Hash）

    static let changes: [String: String] = [
        "addToLibrary": "896ebcb47815681340860d121cb5d494e157e2a78d3950385cd54e0393c67148",
        "removeFromLibrary": "896ebcb47815681340860d121cb5d494e157e2a78d3950385cd54e0393c67148",
        "addItemsToRootlist": "bd9c5cae1ee80ebca05d7ed12fd394216f49a20ce72d9dc762868df0f14522ea",
        "removeItemsFromRootlist": "3422f1866532820a1d8d0560f88542dbdbd35d0377ee5ecd49593590f5f1e86b",
        "addToPlaylist": "47b2a1234b17748d332dd0431534f22450e9ecbb3d5ddcdacbd83368636a0990",
        "removeFromPlaylist": "47b2a1234b17748d332dd0431534f22450e9ecbb3d5ddcdacbd83368636a0990",
    ]

    // MARK: 限额

    /// 单次改动最多曲目数（bridge MAX_SONGS_A_CHANGE）。
    static let maxSongsPerChange = 100
    /// 歌单名长度上限（bridge MAX_NAME_LENGTH）。
    static let maxNameLength = 100
    /// 一次查询变量 JSON 长度上限（bridge MAX_VARIABLES_LENGTH）。
    static let maxVariablesLength = 4096
    /// 临期前多少毫秒续期（bridge RENEW_AHEAD_MS）。
    static let renewAheadMs = 60_000
    /// 单请求超时（bridge REQUEST_LIMIT_MS）。
    static let requestLimitMs = 30_000
    /// 账号资料缓存上限（bridge ACCOUNT_MAX_AGE_MS）。
    static let accountMaxAgeMs = 10 * 60 * 1000
    /// 免费账号要歌前重读套餐的间隔（bridge PLAN_RECHECK_MS）。
    static let planRecheckMs = 30_000
    /// 搜索最多读取行数（bridge SEARCH_MAX_ROWS）。
    static let searchMaxRows = 300
    /// 搜索单页行数（bridge SEARCH_ROWS）。
    static let searchRows = 50
    /// 同一关键词保留的搜索走查数（bridge MAX_SEARCH_WALKS）。
    static let maxSearchWalks = 8

    // MARK: 音频

    /// AES-128-CTR 初始计数器（上游 audio.cjs AUDIO_IV；非全零）。
    static let audioIVHex = "72e067fbddcbcf77ebe8bc643f630d93"
    /// Ogg 流前 Spotify 自有页字节数（上游 OGG_LEAD_BYTES = 0xa7）。
    static let oggLeadBytes = 0xa7
    /// CDN 地址时效（上游 FILE_TTL_MS）。
    static let fileTTLMs = 10 * 60 * 1000
    /// CDN 认为地址失效的状态码（上游 REFUSED）。
    static let refusedStatuses: Set<Int> = [401, 403, 404, 410]
    /// 音质档位（上游 BITRATES，kbit/s；仅 standard/high 两档 Ogg Vorbis）。
    static let bitrates: [AudioQuality: Int] = [.low128: 160, .high320: 320]

    /// 曲目 id：22 位字母数字。
    private static let trackIDRegex = try? NSRegularExpression(
        pattern: "^[0-9A-Za-z]{22}$", options: [])

    static func isTrackID(_ id: String) -> Bool {
        guard let regex = Self.trackIDRegex else { return false }
        let range = NSRange(location: 0, length: id.utf16.count)
        return regex.firstMatch(in: id, options: [], range: range) != nil
    }
}
