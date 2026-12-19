import Foundation
import Security

// MARK: - Navidrome（Subsonic API 1.16.1）客户端
// 契约：serverURL 存 AppSettings.navidromeServerURL；账号/密码/会话一律 Keychain。
// 认证：token = md5(password + salt)，salt 每次请求随机 16 位十六进制。
// 失败语义：HTTP/解析/限流/鉴权失败抛 SourceError；服务端明确空结果返回 nil / 空数组。

enum NavidromeKeychain {
    static let username = "navidrome.username"
    static let password = "navidrome.password"
    static let account = "navidrome.account"
}

/// Navidrome 自签证书信任开关（默认关；Core 只读，故声明在音源模块内）。
enum NavidromeSettings {
    static let allowSelfSigned = SettingKey<Bool>("navidrome.allowSelfSigned", default: false)
}

/// 定向信任代理：仅对用户配置的 Navidrome 主机、且开关打开时接受自签证书；
/// 不对全局 TLS 校验做关闭，其它主机与开关关闭时一律走系统默认校验。
private final class NavidromeTrustDelegate: NSObject, URLSessionDelegate {
    private let lock = NSLock()
    private var allowedHost = ""
    private var trustSelfSigned = false

    func update(host: String, allowSelfSigned: Bool) {
        lock.lock(); defer { lock.unlock() }
        allowedHost = host
        trustSelfSigned = allowSelfSigned
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        lock.lock()
        let host = allowedHost
        let allow = trustSelfSigned
        lock.unlock()

        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard allow, challenge.protectionSpace.host == host, !host.isEmpty else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // 仅对该主机：把叶子证书加入自定义锚点后再评估，接受自签证书。
        let chain = SecTrustCopyCertificateChain(trust)
        if let leaf = (chain as? [SecCertificate])?.first {
            SecTrustSetAnchorCertificates(trust, [leaf] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
        }
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

public final class NavidromeClient: @unchecked Sendable {

    public struct Config: Sendable {
        let serverURL: String
        let username: String
        let password: String
    }

    private let trustDelegate = NavidromeTrustDelegate()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: trustDelegate, delegateQueue: nil)
    }()

    public init() {}

    private static func host(of urlString: String) -> String {
        URLComponents(string: urlString)?.host ?? ""
    }

    // MARK: 配置 / 凭据

    public static var storedConfig: Config? {
        @MainActor get {
            guard let username = Keychain.get(NavidromeKeychain.username),
                  let password = Keychain.get(NavidromeKeychain.password),
                  !username.isEmpty,
                  !SettingsStore.shared.value(AppSettings.navidromeServerURL).isEmpty else { return nil }
            return Config(
                serverURL: SettingsStore.shared.value(AppSettings.navidromeServerURL),
                username: username, password: password
            )
        }
    }

    @MainActor
    public static func save(serverURL: String, username: String, password: String, account: UserAccount) {
        Keychain.set(username, for: NavidromeKeychain.username)
        Keychain.set(password, for: NavidromeKeychain.password)
        Keychain.setJSON(account, for: NavidromeKeychain.account)
        SettingsStore.shared.set(AppSettings.navidromeServerURL, serverURL)
    }

    @MainActor
    public static func clear() {
        Keychain.delete(NavidromeKeychain.username)
        Keychain.delete(NavidromeKeychain.password)
        Keychain.delete(NavidromeKeychain.account)
        // 退出同时清服务器地址，重新登录页不会预填旧服务器（凭据也不该留在设置里）。
        SettingsStore.shared.set(AppSettings.navidromeServerURL, "")
    }

    public static var storedAccount: UserAccount? {
        Keychain.getJSON(UserAccount.self, for: NavidromeKeychain.account)
    }

    // MARK: 认证参数

    private func authParams(config: Config) -> [String: String] {
        Self.queryParams(config: config)
    }

    /// Subsonic 认证参数（抽出为内部静态方法，便于单测核对 v/c/f 口径）。
    static func queryParams(config: Config) -> [String: String] {
        let salt = randomSalt()
        let token = Self.authToken(password: config.password, salt: salt)
        return [
            "u": config.username,
            "t": token,
            "s": salt,
            "v": "1.16.1",
            "c": "Folia",
            "f": "json",
        ]
    }

    /// Subsonic 认证 token = md5(password + salt)（抽出为内部静态方法，便于单测核对）。
    static func authToken(password: String, salt: String) -> String {
        SourceCrypto.md5Hex(password + salt)
    }

    private static func randomSalt() -> String {
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: 请求

    private func get(config: Config, endpoint: String, params: [String: String] = [:]) async throws -> [String: Any] {
        let base = config.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var query = authParams(config: config)
        for (k, v) in params { query[k] = v }

        let allowSelfSigned = await SettingsStore.shared.value(NavidromeSettings.allowSelfSigned)
        trustDelegate.update(host: Self.host(of: config.serverURL), allowSelfSigned: allowSelfSigned)

        guard var comps = URLComponents(string: "\(base)/rest/\(endpoint)") else {
            throw SourceError(.invalidResponse, "Navidrome 地址无效：\(endpoint)")
        }
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else {
            throw SourceError(.invalidResponse, "Navidrome 地址无效：\(endpoint)")
        }
        let req = URLRequest(url: url)

        let data: Data
        let status: Int
        do {
            let (body, resp) = try await session.data(for: req)
            data = body
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw SourceHTTPError.make(error, operation: endpoint)
        }
        guard (200..<300).contains(status) else {
            throw SourceHTTPError.make(HTTPError.badStatus(status, data), operation: endpoint)
        }

        let root = try SourceHTTPError.jsonObject(from: data, operation: endpoint)
        let envelope = SourceJSON.dict(SourceJSON.node(root, "subsonic-response"))
        guard let status = envelope["status"] as? String else {
            throw SourceError(.invalidResponse, "\(endpoint): 缺少 status")
        }
        if status == "ok" { return envelope }
        let error = SourceJSON.dict(envelope["error"])
        let code = SourceJSON.int(error["code"])
        let message = SourceJSON.string(error["message"]) ?? "Subsonic 返回失败"
        // Subsonic 错误码：40 账号/密码错、41/42 鉴权方式不兼容、50 用户不存在——都属登录凭据失效。
        if let code, [40, 41, 42, 50, 401, 403].contains(code) {
            throw SourceError(.authRequired, message, httpStatus: 401)
        }
        throw SourceError(.invalidResponse, "\(endpoint): \(message)")
    }

    // MARK: 账号 / 元信息

    public func ping(config: Config) async throws -> Bool {
        let envelope = try await get(config: config, endpoint: "ping")
        return envelope["status"] as? String == "ok"
    }

    public func getUser(config: Config) async throws -> [String: Any] {
        let envelope = try await get(config: config, endpoint: "getUser", params: ["username": config.username])
        return SourceJSON.dict(envelope["user"])
    }

    // MARK: 浏览 / 搜索

    public func search3(config: Config, query: String, songCount: Int, songOffset: Int,
                       artistCount: Int, albumCount: Int) async throws -> [String: Any] {
        let envelope = try await get(config: config, endpoint: "search3", params: [
            "query": query,
            "songCount": String(songCount),
            "songOffset": String(songOffset),
            "artistCount": String(artistCount),
            "albumCount": String(albumCount),
        ])
        return SourceJSON.dict(envelope["searchResult3"])
    }

    public func albumList2(config: Config, type: String, size: Int, offset: Int) async throws -> [[String: Any]] {
        let envelope = try await get(config: config, endpoint: "getAlbumList2", params: [
            "type": type, "size": String(size), "offset": String(offset),
        ])
        let list = SourceJSON.dict(envelope["albumList2"])
        return SourceJSON.array(list["album"]).compactMap { SourceJSON.dict($0) }
    }

    public func album(config: Config, id: String) async throws -> [String: Any]? {
        let envelope = try await get(config: config, endpoint: "getAlbum", params: ["id": id])
        let album = envelope["album"]
        guard let dict = album as? [String: Any] else { return nil }
        return dict
    }

    public func artist(config: Config, id: String) async throws -> [String: Any]? {
        let envelope = try await get(config: config, endpoint: "getArtist", params: ["id": id])
        let artist = envelope["artist"]
        guard let dict = artist as? [String: Any] else { return nil }
        return dict
    }

    public func artists(config: Config) async throws -> [[String: Any]] {
        let envelope = try await get(config: config, endpoint: "getArtists")
        let artists = SourceJSON.dict(envelope["artists"])
        let indexes = SourceJSON.array(artists["index"])
        return indexes.flatMap { index in
            SourceJSON.array(SourceJSON.dict(index)["artist"]).compactMap { SourceJSON.dict($0) }
        }
    }

    public func song(config: Config, id: String) async throws -> [String: Any]? {
        let envelope = try await get(config: config, endpoint: "getSong", params: ["id": id])
        let song = envelope["song"]
        guard let dict = song as? [String: Any] else { return nil }
        return dict
    }

    // MARK: 歌单 / 收藏

    public func playlists(config: Config) async throws -> [[String: Any]] {
        let envelope = try await get(config: config, endpoint: "getPlaylists")
        let lists = SourceJSON.dict(envelope["playlists"])
        return SourceJSON.array(lists["playlist"]).compactMap { SourceJSON.dict($0) }
    }

    public func playlist(config: Config, id: String) async throws -> [String: Any]? {
        let envelope = try await get(config: config, endpoint: "getPlaylist", params: ["id": id])
        guard let dict = envelope["playlist"] as? [String: Any] else { return nil }
        return dict
    }

    public func starred(config: Config) async throws -> [[String: Any]] {
        let envelope = try await get(config: config, endpoint: "getStarred2")
        let starred = SourceJSON.dict(envelope["starred2"])
        return SourceJSON.array(starred["song"]).compactMap { SourceJSON.dict($0) }
    }

    public func star(config: Config, id: String, starred: Bool) async throws {
        let endpoint = starred ? "star" : "unstar"
        _ = try await get(config: config, endpoint: endpoint, params: ["id": id])
    }

    public func scrobble(config: Config, id: String) async throws {
        _ = try await get(config: config, endpoint: "scrobble", params: [
            "id": id, "time": String(Int(Date().timeIntervalSince1970 * 1000)), "submission": "true",
        ])
    }

    public func updatePlaylist(config: Config, playlistID: String, songIdsToAdd: [String]) async throws {
        for songId in songIdsToAdd {
            _ = try await get(config: config, endpoint: "updatePlaylist", params: [
                "playlistId": playlistID, "songIdToAdd": songId,
            ])
        }
    }

    // MARK: 歌词

    public func lyricsBySongId(config: Config, id: String) async throws -> [Any]? {
        let envelope = try await get(config: config, endpoint: "getLyricsBySongId", params: [
            "id": id, "enhanced": "true",
        ])
        let list = SourceJSON.dict(envelope["lyricsList"])
        return list["structuredLyrics"] as? [Any]
    }

    public func lyrics(config: Config, artist: String, title: String) async throws -> String? {
        let envelope = try await get(config: config, endpoint: "getLyrics", params: [
            "artist": artist, "title": title,
        ])
        let lyrics = SourceJSON.dict(envelope["lyrics"])
        return SourceJSON.string(lyrics["value"])
    }

    // MARK: 稳定直链（流 / 封面）

    public func streamURL(config: Config, songID: String, format: String?) -> URL {
        var params = authParams(config: config)
        params["id"] = songID
        if let format { params["format"] = format }
        return Self.endpointURL(serverURL: config.serverURL, path: "/rest/stream", params: params)
    }

    public func coverArtURL(config: Config, coverArtID: String, size: Int) -> URL {
        var params = authParams(config: config)
        params["id"] = coverArtID
        params["size"] = String(size)
        return Self.endpointURL(serverURL: config.serverURL, path: "/rest/getCoverArt", params: params)
    }

    /// 用 URLComponents 安全组装直链（服务地址/参数自动百分号编码），不再 URL(string:)! 强解包。
    private static func endpointURL(serverURL: String, path: String, params: [String: String]) -> URL {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var components = URLComponents(string: base + path)
        if components != nil {
            components?.queryItems = params.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            if let url = components?.url { return url }
        }
        // 服务地址非法（含空格/残缺）时返回不可达 URL 走播放失败分支，绝不崩溃。
        return URL(fileURLWithPath: "/invalid-server-url")
    }
}
