import Foundation
import Combine

// MARK: - 音源协议（对齐上游 Folium 2 能力族 docs/folium/sources.md）
// 约定（与上游一致，红线）：
//  「没有」和「没问到」分开：确实没有 → 返回 nil / 空页；请求失败/超时/限流/解析失败 → throw SourceError。
//  凭据一律 Keychain，禁止硬编码。

public enum SourceErrorCode: String, Codable, Sendable {
    case authRequired = "auth-required"
    case vipRequired = "vip-required"
    case regionBlocked = "region-blocked"
    case network = "network"
    case invalidResponse = "invalid-response"
    case rateLimited = "rate-limited"
    case notAvailable = "not-available"
    case notConfigured = "not-configured"
    case copyrightBlocked = "copyright"
    case unknown = "unknown"
}

public struct SourceError: Error, Hashable, Sendable {
    public var code: SourceErrorCode
    public var message: String
    public var httpStatus: Int?
    public var retryAfterMs: Int?
    /// 仅当底层确实是用户侧网络问题（断网、超时、连接丢失、DNS 失败、蜂窝数据被禁）时为 true。
    /// 服务端 5xx、限流、解析/JS 失败等都不是「网络差」，UI 不得据此显示弱网文案。
    public var isConnectivityFailure: Bool
    public init(_ code: SourceErrorCode, _ message: String,
                httpStatus: Int? = nil, retryAfterMs: Int? = nil,
                isConnectivityFailure: Bool = false) {
        self.code = code; self.message = message
        self.httpStatus = httpStatus; self.retryAfterMs = retryAfterMs
        self.isConnectivityFailure = isConnectivityFailure
    }

    /// 把底层传输错误分型：只有明确属于用户侧连通性问题的 URLError 才标成网络差；
    /// 超时单独给「请求超时」（服务端卡住也会超时，不该武断说用户网络差），
    /// 用户取消与其它系统/脚本错误归为 unknown。
    public static func transport(_ error: Error, message: String, httpStatus: Int? = nil) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。", httpStatus: httpStatus) }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                return SourceError(.unknown, "请求已取消。", httpStatus: httpStatus)
            }
            if urlError.code == .timedOut {
                return SourceError(.network, "请求超时，请稍后重试。", httpStatus: httpStatus)
            }
            let connectivity: Set<URLError.Code> = [
                .notConnectedToInternet, .networkConnectionLost,
                .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
            ]
            if connectivity.contains(urlError.code) {
                return SourceError(.network, message, httpStatus: httpStatus, isConnectivityFailure: true)
            }
        }
        return SourceError(.unknown, message, httpStatus: httpStatus)
    }
}

/// 音源可用性（对齐 getAvailability：未配置 / 可用 / 运行时不可用）
public enum SourceAvailability: Hashable, Sendable {
    case ready
    case needsConfiguration(String)   // 提示文案，如「填写服务器地址」
    case unavailable(String)
}

/// 登录方式
public enum AuthMethod: Hashable, Sendable {
    case qrCode          // 扫码：provider 产出二维码内容字符串与轮询
    case credentials     // 账号密码 / 手机号验证码表单
    case webCookie       // 网页登录后填 Cookie
    case serverURL       // Navidrome 等自托管：地址+账号密码
}

/// 扫码登录会话：UI 显示 qrPayload 生成的二维码，轮询 poll() 直到成功/过期
public protocol QRLoginSession: AnyObject {
    var qrPayload: String { get }
    func poll() async throws -> QRLoginState
    func cancel()
}

public enum QRLoginState: Hashable, Sendable {
    case waiting        // 未扫
    case scanned        // 已扫待确认
    case confirmed(UserAccount)
    case expired
}

/// 音源能力声明（对齐 requires: search@1 / songs@1 / playback.audio@1 / lyrics@1 / auth@1 /
/// library@1 / catalog@1 / recommendations@1 / mutations@1 / covers@1）
public struct SourceCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let search           = SourceCapabilities(rawValue: 1 << 0)
    public static let songs            = SourceCapabilities(rawValue: 1 << 1)
    public static let playbackAudio    = SourceCapabilities(rawValue: 1 << 2)
    public static let lyrics           = SourceCapabilities(rawValue: 1 << 3)
    public static let auth             = SourceCapabilities(rawValue: 1 << 4)
    public static let library          = SourceCapabilities(rawValue: 1 << 5)
    public static let catalog          = SourceCapabilities(rawValue: 1 << 6)
    public static let recommendations  = SourceCapabilities(rawValue: 1 << 7)
    public static let mutations        = SourceCapabilities(rawValue: 1 << 8)
    public static let covers           = SourceCapabilities(rawValue: 1 << 9)
    /// 跨源歌词匹配（lyrics@1.crossSource）
    public static let crossSourceLyrics = SourceCapabilities(rawValue: 1 << 10)
}

/// 外部播放器驱动（对齐上游 playback.external@1：DRM 音源由音源自己的播放器出声，
/// 宿主驱动并跟随其时钟；Apple Music WKWebView companion 走此路线）。
@MainActor
public protocol ExternalPlaybackDriving: AnyObject {
    func play(song: Song, startSec: Double) async throws
    func pause() async
    func resume() async
    func seek(to seconds: Double) async
    /// 0...1
    func setVolume(_ volume: Float) async
    /// 宿主每 500ms 轮询；nil = 未加载
    func status() async -> ExternalPlaybackStatus?
    func stop() async
}

public struct ExternalPlaybackStatus: Hashable, Sendable {
    public var songId: String?
    public var isPlaying: Bool
    public var positionSec: Double
    public var durationSec: Double
    public init(songId: String? = nil, isPlaying: Bool = false, positionSec: Double = 0, durationSec: Double = 0) {
        self.songId = songId; self.isPlaying = isPlaying
        self.positionSec = positionSec; self.durationSec = durationSec
    }
}

/// 统一音源协议。所有方法 async；不支持的能力抛 SourceError(.notAvailable)。
/// 实现放 Folia/Sources/<Name>/，在 SourceBootstrap.registerBuiltins 注册。
public protocol AudioSource: AnyObject {
    /// 短 id："local" / "navidrome" / "kugou" / "qq" / "netease" / "bodian" / "ytm" / "spotify" / "appleMusic"
    var id: String { get }
    var displayName: String { get }
    /// 记号：一个字 + 颜色（对齐上游 mark，不用平台商标图）
    var markGlyph: String { get }
    var markColorHex: String { get }
    var capabilities: SourceCapabilities { get }
    var availability: SourceAvailability { get }
    /// 该音源可选音质（音质自选 UI 用）
    var supportedQualities: [AudioQuality] { get }

    // search@1
    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage
    // songs@1
    func song(id: String) async throws -> Song?
    // playback.audio@1：取播放流（quality 传用户首选，音源内部回退）
    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream
    // lyrics@1：确实没有返回 nil
    func lyrics(for song: Song) async throws -> LyricData?
    /// 跨源配歌词：song 可以来自别的音源/本地（capability 含 crossSourceLyrics 才实现）
    func lyricsCrossSource(for song: Song) async throws -> LyricData?

    // auth@1
    var authMethods: [AuthMethod] { get }
    var currentAccount: UserAccount? { get }
    func startQRLogin() async throws -> QRLoginSession
    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount
    func login(cookie: String) async throws -> UserAccount
    func logout() async

    // library@1 / catalog@1
    func userPlaylists() async throws -> [PlaylistSummary]
    func playlist(id: String) async throws -> PlaylistDetail
    func favoriteSongs() async throws -> [Song]
    func album(id: String) async throws -> PlaylistDetail
    func artistTopSongs(id: String) async throws -> [Song]

    // recommendations@1
    func dailyRecommendations() async throws -> [Song]

    // mutations@1
    func setLiked(song: Song, liked: Bool) async throws
    func isLiked(song: Song) async throws -> Bool
    func addSongs(_ songs: [Song], toPlaylist id: String) async throws
    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws
    func createPlaylist(name: String) async throws -> PlaylistSummary

    // covers@1：按尺寸取封面 URL
    func coverURL(for song: Song, size: Int) -> URL?

    /// playback.external@1：非 nil 时该音源的歌走外部播放路线（audioStream 不会被调用）
    @MainActor var externalPlayback: ExternalPlaybackDriving? { get }
}

/// 默认实现：未声明的能力统一抛 notAvailable，实现方只写自己有的
public extension AudioSource {
    var supportedQualities: [AudioQuality] { [.low128, .high320] }
    var authMethods: [AuthMethod] { [] }
    var currentAccount: UserAccount? { nil }
    func search(keyword: String, page: Int, pageSize: Int) async throws -> SearchPage { throw SourceError(.notAvailable, "\(id) 不支持搜索") }
    func song(id: String) async throws -> Song? { throw SourceError(.notAvailable, "\(id) 不支持按 id 取歌") }
    func audioStream(for song: Song, quality: AudioQuality) async throws -> AudioStream { throw SourceError(.notAvailable, "\(id) 不支持播放") }
    func lyrics(for song: Song) async throws -> LyricData? { nil }
    func lyricsCrossSource(for song: Song) async throws -> LyricData? { nil }
    func startQRLogin() async throws -> QRLoginSession { throw SourceError(.notAvailable, "\(id) 不支持扫码登录") }
    func login(username: String, password: String, serverURL: String?) async throws -> UserAccount { throw SourceError(.notAvailable, "\(id) 不支持账号登录") }
    func login(cookie: String) async throws -> UserAccount { throw SourceError(.notAvailable, "\(id) 不支持 Cookie 登录") }
    func logout() async {}
    func userPlaylists() async throws -> [PlaylistSummary] { [] }
    func playlist(id: String) async throws -> PlaylistDetail { throw SourceError(.notAvailable, "\(id) 不支持歌单") }
    func favoriteSongs() async throws -> [Song] { [] }
    func album(id: String) async throws -> PlaylistDetail { throw SourceError(.notAvailable, "\(id) 不支持专辑") }
    func artistTopSongs(id: String) async throws -> [Song] { [] }
    func dailyRecommendations() async throws -> [Song] { [] }
    func setLiked(song: Song, liked: Bool) async throws { throw SourceError(.notAvailable, "\(id) 不支持红心") }
    func isLiked(song: Song) async throws -> Bool { false }
    func addSongs(_ songs: [Song], toPlaylist id: String) async throws { throw SourceError(.notAvailable, "\(id) 不支持歌单改动") }
    func removeSongs(_ songIds: [String], fromPlaylist id: String) async throws { throw SourceError(.notAvailable, "\(id) 不支持歌单改动") }
    func createPlaylist(name: String) async throws -> PlaylistSummary { throw SourceError(.notAvailable, "\(id) 不支持建歌单") }
    func coverURL(for song: Song, size: Int) -> URL? { song.coverUrl.flatMap(URL.init(string:)) }
    @MainActor var externalPlayback: ExternalPlaybackDriving? { nil }
}

/// 音源注册表：设置页「音源」一行一个；启用/停用即时生效
@MainActor
public final class SourceRegistry: ObservableObject {
    public static let shared = SourceRegistry()
    @Published public private(set) var sources: [AudioSource] = []
    @Published public var enabledIds: Set<String> = [] {
        didSet {
            guard !seedingDefaults else { return }
            UserDefaults.standard.set(Array(enabledIds), forKey: "sources.enabled")
        }
    }
    /// 首次启动：所有内置/在线音源注册期间都默认启用，全部注册完再一次性落盘。
    private var seedingDefaults = false

    private init() {
        if let saved = UserDefaults.standard.array(forKey: "sources.enabled") as? [String] {
            enabledIds = Set(saved)
        } else {
            seedingDefaults = true
        }
    }

    public func register(_ source: AudioSource) {
        sources.removeAll { $0.id == source.id }
        sources.append(source)
        if seedingDefaults {
            // 首次启动不写盘的插入：didSet 里 guard seedingDefaults 拦住了 UserDefaults 写入，
            // 否则首个注册的 local 一 insert 就把 key 写死，后续在线音源全被排除在默认启用之外。
            enabledIds.insert(source.id)
        }
        objectWillChange.send()
    }

    /// 所有音源注册完毕后调用：把默认启用集合一次性写入 UserDefaults。
    public func finishSeedingDefaults() {
        guard seedingDefaults else { return }
        seedingDefaults = false
        UserDefaults.standard.set(Array(enabledIds), forKey: "sources.enabled")
    }

    /// 登录成功后自动启用该音源（否则登录了也不会进入首页/歌单/收藏聚合）。
    public func enable(_ id: String) {
        guard !enabledIds.contains(id) else { return }
        enabledIds.insert(id)
    }

    public func source(_ id: String) -> AudioSource? { sources.first { $0.id == id } }
    public func activeSource(_ id: String) -> AudioSource? {
        guard enabledIds.contains(id) else { return nil }
        return source(id)
    }
    public var enabledSources: [AudioSource] { sources.filter { enabledIds.contains($0.id) } }
}