import Foundation

/// 网易云音质档位（映射契约 AudioQuality）
enum NeteaseQuality: String {
    case standard   // 128k
    case higher     // 320k
    case lossless   // FLAC

    var level: String { rawValue }
    var audioQuality: AudioQuality {
        switch self {
        case .standard: return .low128
        case .higher: return .high320
        case .lossless: return .lossless
        }
    }
}

/// 网易云内部 JSON 取值辅助（上游响应结构为嵌套对象/数组）
enum NeteaseJSON {
    static func object(_ any: Any?) -> [String: Any] {
        any as? [String: Any] ?? [:]
    }
    static func array(_ any: Any?) -> [Any] {
        any as? [Any] ?? []
    }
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
        return nil
    }
}

/// 网易云 HTTP 通道：weapi 加密请求 + Cookie 会话持久化（Keychain）。
final class NeteaseAPI {
    let base = "https://music.163.com"
    private let session: HTTPSession

    init(session: HTTPSession = HTTPSession(name: "netease", defaultHeaders: [
        "Referer": "https://music.163.com/",
        "Origin": "https://music.163.com",
        "Content-Type": "application/x-www-form-urlencoded",
    ])) {
        self.session = session
    }

    /// 退出登录时清掉 weapi 会话 Cookie 罐。
    func clearSession() {
        session.clearCookies()
    }

    // MARK: 内部请求

    private func weapiPost(path: String, body: [String: Any]) async throws -> [String: Any] {
        var body = body
        let stored = NeteaseSession.load()
        if let csrf = stored.csrfToken { body["csrf_token"] = csrf }
        guard let packed = NeteaseCrypto.weapi(params: body) else {
            throw SourceError(.invalidResponse, "网易云请求加密失败")
        }
        var headers: [String: String] = [:]
        if let cookie = stored.cookieHeader { headers["Cookie"] = cookie }
        let response: HTTPResponse
        do {
            response = try await session.postForm(base + path, form: [
                "params": packed.params,
                "encSecKey": packed.encSecKey,
            ], headers: headers)
        } catch {
            throw Self.mapHTTPError(error)
        }
        persistCookies(from: response)
        let json: [String: Any]
        do {
            json = try response.json() as? [String: Any] ?? [:]
        } catch {
            throw SourceError(.invalidResponse, "网易云响应解析失败")
        }
        try Self.checkResponse(json)
        return json
    }

    /// 登录接口单独走：响应 Cookie 即会话；失败按状态码映射。
    private func weapiLoginPost(path: String, body: [String: Any]) async throws -> [String: Any] {
        guard let packed = NeteaseCrypto.weapi(params: body) else {
            throw SourceError(.invalidResponse, "网易云请求加密失败")
        }
        let response: HTTPResponse
        do {
            response = try await session.postForm(base + path, form: [
                "params": packed.params,
                "encSecKey": packed.encSecKey,
            ])
        } catch {
            throw Self.mapHTTPError(error)
        }
        persistCookies(from: response)
        let json: [String: Any]
        do {
            json = try response.json() as? [String: Any] ?? [:]
        } catch {
            throw SourceError(.invalidResponse, "网易云登录响应解析失败")
        }
        // 301 / -401 / -460：会话或校验失败
        if let code = NeteaseJSON.int(json["code"]), [301, -401, -460].contains(code) {
            throw SourceError(.authRequired, "网易云登录态已失效", httpStatus: 401)
        }
        return json
    }

    private func persistCookies(from response: HTTPResponse) {
        var stored = NeteaseSession.load()
        let setCookies = response.headers.filter { $0.key.caseInsensitiveCompare("Set-Cookie") == .orderedSame }
        if !setCookies.isEmpty {
            stored.apply(setCookieHeaders: Array(setCookies.values))
            stored.save()
        }
    }

    static func checkResponse(_ json: [String: Any]) throws {
        guard let code = NeteaseJSON.int(json["code"]) else { return }
        switch code {
        case 301, -200, -401, -460:
            throw SourceError(.authRequired, "网易云登录态已失效", httpStatus: 401)
        case -462, 8821:
            throw SourceError(.authRequired, "网易云要求安全验证，请在设置中重新登录", httpStatus: 401)
        case -447, -410:
            throw SourceError(.rateLimited, "网易云请求被风控拦截，请稍后再试", httpStatus: code)
        case 512:
            throw SourceError(.regionBlocked, "网易云该地区不可用", httpStatus: 403)
        case 408, 500:
            throw SourceError(.network, "网易云服务暂不可用", httpStatus: code)
        default:
            break
        }
    }

    static func mapHTTPError(_ error: Error) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                switch status {
                case 401: return SourceError(.authRequired, "网易云登录态已失效", httpStatus: status)
                case 403: return SourceError(.notAvailable, "网易云拒绝访问（可能受版权或地区限制）", httpStatus: status)
                case 429: return SourceError(.rateLimited, "网易云请求过于频繁", httpStatus: status)
                case 500...599: return SourceError(.network, "网易云服务暂不可用", httpStatus: status)
                default: return SourceError(.invalidResponse, "网易云请求失败", httpStatus: status)
                }
            case .transport(let underlying):
                return SourceError.transport(underlying, message: "网易云网络错误：\(underlying.localizedDescription)")
            case .invalidURL(let url):
                return SourceError(.invalidResponse, "网易云地址无效: \(url)")
            }
        }
        return SourceError(.unknown, error.localizedDescription)
    }

    // MARK: 业务接口

    func search(keyword: String, offset: Int, limit: Int) async throws -> [String: Any] {
        let json = try await weapiRequest(path: "/weapi/search/get", body: [
            "s": keyword, "type": 1, "limit": limit, "offset": offset,
        ])
        return NeteaseJSON.object(json["result"])
    }

    func songDetail(id: String) async throws -> [String: Any] {
        let json = try await weapiRequest(path: "/weapi/v3/song/detail", body: [
            "c": [["id": id]],
        ])
        let songs = NeteaseJSON.array(json["songs"])
        guard let first = songs.first as? [String: Any] else {
            throw SourceError(.invalidResponse, "网易云歌曲详情缺失")
        }
        return first
    }

    /// 取播放流；返回 url / 码率 / 类型。服务端无该档位 url 时由调用方降级。
    func songURLs(ids: [String], level: String) async throws -> [[String: Any]] {
        let json = try await weapiRequest(path: "/weapi/song/enhance/player/url/v1", body: [
            "ids": ids, "level": level, "encodeType": "mp3",
        ])
        return NeteaseJSON.array(json["data"]).compactMap { $0 as? [String: Any] }
    }

    func lyrics(id: String) async throws -> [String: Any] {
        try await weapiRequest(path: "/weapi/song/lyric", body: [
            "id": id, "lv": -1, "tv": -1, "cv": -1,
        ])
    }

    func recommendSongs() async throws -> [Any] {
        let json = try await weapiRequest(path: "/weapi/v1/discovery/recommend/songs", body: [:])
        return NeteaseJSON.array(json["dailySongs"])
    }

    func playlistDetail(id: String) async throws -> [String: Any] {
        let json = try await weapiRequest(path: "/weapi/v6/playlist/detail", body: [
            "id": id, "n": 1000, "s": 0,
        ])
        return NeteaseJSON.object(json["playlist"])
    }

    func userPlaylists(uid: String) async throws -> [Any] {
        let json = try await weapiRequest(path: "/weapi/user/playlist", body: ["uid": uid])
        return NeteaseJSON.array(json["playlist"])
    }

    func artistTopSongs(uid: String) async throws -> [String: Any] {
        try await weapiRequest(path: "/weapi/v1/artist/\(uid)", body: ["id": uid])
    }

    func setLike(trackId: String, liked: Bool) async throws {
        let timestamp = Int(Date().timeIntervalSince1970 * 1000)
        _ = try await weapiRequest(path: "/weapi/song/like", body: [
            "trackId": trackId, "like": liked, "timestamp": timestamp,
        ])
    }

    func accountDetail() async throws -> [String: Any] {
        try await weapiRequest(path: "/weapi/nuser/account/get", body: [:])
    }

    // MARK: 登录

    /// 手机号 + 密码（密码 md5 后提交，上游 NeteaseCloudMusicApi 同款）
    func loginCellphone(phone: String, password: String) async throws -> [String: Any] {
        let md5Password = NeteaseCrypto.md5Hex(password)
        let json = try await weapiLoginPost(path: "/weapi/login/cellphone", body: [
            "phone": phone, "password": md5Password,
            "rememberLogin": true, "countrycode": "86",
        ])
        applyInlineCookie(from: json)
        return json
    }

    /// 有些网关只在响应 JSON 的 `cookie` 字段回会话串而不回 Set-Cookie 头；这里补一次合并落盘。
    private func applyInlineCookie(from json: [String: Any]) {
        let inline = NeteaseJSON.string(json["cookie"])
        guard !inline.isEmpty else { return }
        var stored = NeteaseSession.load()
        stored.apply(setCookieHeaders: [inline])
        stored.save()
    }

    /// 申请扫码 key；二维码内容由 key 拼成。
    func qrUnikey() async throws -> String {
        let json = try await weapiRequest(path: "/weapi/login/qrcode/unikey", body: ["type": 1])
        let key = NeteaseJSON.string(json["unikey"])
        guard !key.isEmpty else {
            throw SourceError(.invalidResponse, "网易云二维码 key 获取失败")
        }
        return key
    }

    /// 轮询扫码状态：801 待扫 / 802 已扫待确认 / 800 过期 / 200 确认。
    /// 与 NeteaseCloudMusicApi 的 `/weapi/login/qrcode/client/login` 一致：必须走 weapi 加密 POST
    /// （params/encSecKey 表单），GET 带明文 key 会被服务端拒绝、永远停在等待。
    func qrLoginPoll(key: String) async throws -> (code: Int, cookie: String?) {
        let json = try await weapiPost(path: "/weapi/login/qrcode/client/login", body: [
            "key": key, "type": 1,
        ])
        let code = NeteaseJSON.int(json["code"]) ?? 0
        let cookie = NeteaseJSON.string(json["cookie"]).isEmpty ? nil : NeteaseJSON.string(json["cookie"])
        if let cookie {
            // JSON 里的 cookie 串是兜底（部分网关不回 Set-Cookie 头）；先落盘，后续 accountDetail 才带得上。
            var stored = NeteaseSession.load()
            stored.apply(setCookieHeaders: [cookie])
            stored.save()
        }
        return (code, cookie)
    }

    private func weapiRequest(path: String, body: [String: Any]) async throws -> [String: Any] {
        try await weapiPost(path: path, body: body)
    }
}
