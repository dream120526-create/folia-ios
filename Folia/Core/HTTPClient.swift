import Foundation

// MARK: - HTTP 客户端（URLSession 封装；除 FFmpeg 外不引第三方网络库）
// 每个音源一个命名会话：独立 Cookie 罐 + 默认头；凭据持久化走 Keychain。

public struct HTTPResponse {
    public let data: Data
    public let statusCode: Int
    public let headers: [String: String]
    public var text: String { String(data: data, encoding: .utf8) ?? "" }
    public func json() throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
    public func decode<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try decoder.decode(type, from: data)
    }
}

public enum HTTPError: Error {
    case badStatus(Int, Data)
    case transport(Error)
    case invalidURL(String)
}

/// 命名会话：cookie 自动携带（HTTPCookieStorage 独立实例），UA/Referer 可配。
public final class HTTPSession: @unchecked Sendable {
    public let name: String
    public var defaultHeaders: [String: String]
    private let session: URLSession
    private let cookieStorage: HTTPCookieStorage

    public init(name: String, defaultHeaders: [String: String] = [:]) {
        self.name = name
        self.defaultHeaders = defaultHeaders
        let config = URLSessionConfiguration.default
        let storage = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "folia.session.\(name)")
        config.httpCookieStorage = storage
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.cookieStorage = storage
        self.session = URLSession(configuration: config)
    }

    public func setCookies(fromHeader header: String, for url: URL) {
        let fields = ["Set-Cookie": header]
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
            cookieStorage.setCookie(cookie)
        }
    }

    public func cookieHeader(for url: URL) -> String? {
        let cookies = cookieStorage.cookies(for: url) ?? []
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    public func clearCookies() {
        for c in cookieStorage.cookies ?? [] { cookieStorage.deleteCookie(c) }
    }

    public func request(
        _ method: String,
        _ urlString: String,
        query: [String: String]? = nil,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> HTTPResponse {
        guard var comps = URLComponents(string: urlString) else { throw HTTPError.invalidURL(urlString) }
        if let query, !query.isEmpty {
            var items = comps.queryItems ?? []
            items.append(contentsOf: query.map { URLQueryItem(name: $0.key, value: $0.value) })
            comps.queryItems = items
        }
        guard let url = comps.url else { throw HTTPError.invalidURL(urlString) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        for (k, v) in defaultHeaders { req.setValue(v, forHTTPHeaderField: k) }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let timeout { req.timeoutInterval = timeout }
        do {
            let (data, resp) = try await session.data(for: req)
            let http = resp as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            var headerMap: [String: String] = [:]
            for (k, v) in http?.allHeaderFields ?? [:] {
                if let ks = k as? String, let vs = v as? String { headerMap[ks] = vs }
            }
            guard (200..<300).contains(status) else { throw HTTPError.badStatus(status, data) }
            return HTTPResponse(data: data, statusCode: status, headers: headerMap)
        } catch let e as HTTPError {
            throw e
        } catch let e as CancellationError {
            throw e
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw HTTPError.transport(error)
        }
    }

    public func get(_ url: String, query: [String: String]? = nil, headers: [String: String] = [:]) async throws -> HTTPResponse {
        try await request("GET", url, query: query, headers: headers)
    }
    public func post(_ url: String, body: Data?, headers: [String: String] = [:]) async throws -> HTTPResponse {
        try await request("POST", url, headers: headers, body: body)
    }
    public func postForm(_ url: String, form: [String: String], headers: [String: String] = [:]) async throws -> HTTPResponse {
        let encoded = form.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        var h = headers
        h["Content-Type"] = "application/x-www-form-urlencoded"
        return try await request("POST", url, headers: h, body: Data(encoded.utf8))
    }
    public func postJSON(_ url: String, json: Any, headers: [String: String] = [:]) async throws -> HTTPResponse {
        var h = headers
        h["Content-Type"] = "application/json"
        let body = try JSONSerialization.data(withJSONObject: json)
        return try await request("POST", url, headers: h, body: body)
    }
}

/// 会话池：音源 id → 会话
public enum HTTPPool {
    nonisolated(unsafe) private static var sessions: [String: HTTPSession] = [:]
    private static let lock = NSLock()
    public static func session(_ name: String) -> HTTPSession {
        lock.lock(); defer { lock.unlock() }
        if let s = sessions[name] { return s }
        let s = HTTPSession(name: name, defaultHeaders: [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        ])
        sessions[name] = s
        return s
    }
}

// MARK: - 沙盒文件布局

public enum AppPaths {
    public static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    public static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
    public static var applicationSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// 本地音乐库：Documents/LocalMusic/
    public static var localMusic: URL {
        let url = documents.appendingPathComponent("LocalMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// 播放页视频背景：Documents/VideoLayers/
    public static var videoLayers: URL {
        let url = documents.appendingPathComponent("VideoLayers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// 模组目录：ApplicationSupport/Mods/<modId>/
    public static var mods: URL {
        let url = applicationSupport.appendingPathComponent("Mods", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// 封面/图片缓存
    public static var imageCache: URL {
        let url = caches.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}