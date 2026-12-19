import Foundation
import CryptoKit

/// YTM 内部 JSON 取值辅助
enum YTMJSON {
    static func object(_ any: Any?) -> [String: Any] { any as? [String: Any] ?? [:] }
    static func array(_ any: Any?) -> [Any] { any as? [Any] ?? [] }
    static func string(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
    static func double(_ any: Any?) -> Double? {
        if let n = any as? Double { return n }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}

/// YouTube Music InnerTube 客户端（WEB_REMIX）。
/// 端点结构对齐上游 sources/ytm/main/ytmApiBridge.cjs：music.youtube.com/youtubei/v1/<op>。
final class YTMClient {
    let origin = "https://music.youtube.com"
    private let session: HTTPSession
    private let clientVersion = "1.20260707.12.00"

    /// 桌面 Chrome UA（对齐上游 webSignIn.desktopChromeName；网页登录 WebView 与请求同口径）。
    static let desktopChromeUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    init(session: HTTPSession = HTTPSession(name: "ytm", defaultHeaders: [
        "Origin": "https://music.youtube.com",
        "Referer": "https://music.youtube.com/",
        "Content-Type": "application/json",
        "X-YouTube-Client-Name": "67",
    ])) {
        self.session = session
    }

    /// 退出登录时清掉 InnerTube 会话 Cookie 罐。
    func clearSession() {
        session.clearCookies()
    }

    // MARK: InnerTube 请求

    static func contextBody(clientVersion: String) -> [String: Any] {
        [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "zh-CN",
                    "timeZone": "UTC",
                    "utcOffsetMinutes": 0,
                ],
            ],
        ]
    }

    func request(endpoint: String, extra: [String: Any], cookieOverride: String? = nil) async throws -> [String: Any] {
        var body = Self.contextBody(clientVersion: clientVersion)
        for (k, v) in extra { body[k] = v }
        var headers: [String: String] = [
            "X-YouTube-Client-Version": clientVersion,
        ]
        if let cookie = cookieOverride ?? YTMSession.load()?.cookie, !cookie.isEmpty {
            headers["Cookie"] = cookie
            for (k, v) in Self.authorizationHeaders(cookie: cookie, origin: origin) { headers[k] = v }
        }
        let response: HTTPResponse
        do {
            response = try await session.postJSON(origin + "/youtubei/v1/" + endpoint,
                                                  json: body, headers: headers)
        } catch {
            throw Self.mapHTTPError(error)
        }
        let json: [String: Any]
        do { json = try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "YouTube Music 响应解析失败") }
        if let error = json["error"] as? [String: Any],
           let code = YTMJSON.int(error["code"]) {
            if code == 401 { throw SourceError(.authRequired, "YouTube Music 登录态已失效", httpStatus: code) }
            if code == 403 { throw SourceError(.notAvailable, "YouTube Music 拒绝访问（可能受版权或地区限制）", httpStatus: code) }
            throw SourceError(.invalidResponse, "YouTube Music 请求被拒绝（code \(code)）", httpStatus: code)
        }
        return json
    }

    static func mapHTTPError(_ error: Error) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                switch status {
                case 401: return SourceError(.authRequired, "YouTube Music 登录态已失效", httpStatus: status)
                case 403: return SourceError(.notAvailable, "YouTube Music 拒绝访问（可能受版权或地区限制）", httpStatus: status)
                case 429: return SourceError(.rateLimited, "YouTube Music 请求过于频繁", httpStatus: status)
                case 500...599: return SourceError(.network, "YouTube Music 服务暂不可用", httpStatus: status)
                default: return SourceError(.invalidResponse, "YouTube Music 请求失败", httpStatus: status)
                }
            case .transport(let underlying):
                if underlying is CancellationError { return SourceError(.unknown, "请求已取消。") }
                return SourceError.transport(underlying, message: "YouTube Music 网络错误：\(underlying.localizedDescription)")
            case .invalidURL(let url): return SourceError(.invalidResponse, "YouTube Music 地址无效: \(url)")
            }
        }
        return SourceError(.unknown, error.localizedDescription)
    }

    /// Google 账号请求头：Authorization: SAPISIDHASH <ts>_<SHA1(SAPISID origin ts)>。
    static func authorizationHeaders(cookie: String, origin: String) -> [String: String] {
        var map: [String: String] = [:]
        for entry in cookie.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !value.isEmpty, map[name] == nil { map[name] = value }
        }
        guard let sapisid = map["SAPISID"] ?? map["__Secure-3PAPISID"] ?? map["__Secure-1PAPISID"],
              !sapisid.isEmpty else { return [:] }
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let input = "\(sapisid) \(origin) \(timestamp)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
            .map { String(format: "%02x", $0) }.joined()
        var headers: [String: String] = [
            "Authorization": "SAPISIDHASH \(timestamp)_\(digest)",
            "X-Goog-AuthUser": "0",
            "X-Origin": origin,
        ]
        if let pageId = map["PAGE_ID"], !pageId.isEmpty { headers["X-Goog-PageId"] = pageId }
        return headers
    }

    // MARK: 业务端点

    func search(query: String) async throws -> [String: Any] {
        try await request(endpoint: "search", extra: ["query": query])
    }

    func browse(browseId: String) async throws -> [String: Any] {
        try await request(endpoint: "browse", extra: ["browseId": browseId])
    }

    func next(videoId: String) async throws -> [String: Any] {
        try await request(endpoint: "next", extra: ["videoId": videoId])
    }

    func player(videoId: String) async throws -> [String: Any] {
        try await request(endpoint: "player", extra: ["videoId": videoId])
    }

    func accountsList(cookie: String? = nil) async throws -> [String: Any] {
        try await request(endpoint: "account/accounts_list", extra: [:], cookieOverride: cookie)
    }
}
