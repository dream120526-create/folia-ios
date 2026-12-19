import Foundation
import Security

// MARK: - QQ 网页扫码登录（ptlogin2 公开 HTTP 轮询）
// 流程对齐上游 services/auth/ptlogin.js：
//   1. GET /ssl/ptqrshow 取二维码 PNG 与 qrsig（Set-Cookie）；
//   2. GET /ssl/ptqrlogin 轮询状态，ptqrtoken = hash33(qrsig, 0)；
//   3. 确认后沿 check_sig → login_jump → authorize 换到 code，
//      再调 musicu QQConnectLogin.LoginServer/QQLogin 换取 musickey/musicid 落 Keychain。
// MQTT 常驻链路按任务要求豁免；QIMEI 设备引导未移植，若被风控拦截会抛 SourceError，Cookie 粘贴仍是兜底。

enum QQPtlLoginConfig {
    static let ptloginHost = "https://xui.ptlogin2.qq.com"
    static let loginJump = "https://graph.qq.com/oauth2.0/login_jump"
    static let authorize = "https://graph.qq.com/oauth2.0/authorize"
    static let redirect = "https://y.qq.com/portal/wx_redirect.html"
    static let musicu = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    static let appid = "716027609"
    static let connectClientID = "100497308"
    static let scope = "get_user_info,get_app_friends"
}

public final class QQPtlLoginSession: QRLoginSession, @unchecked Sendable {

    public let qrPayload: String

    private let session: HTTPSession
    private let redirectSession: URLSession
    private let qrsig: String
    private var state = ""
    private var confirmed = false
    private var cancelled = false

    private init(session: HTTPSession, qrsig: String, qrPayload: String) {
        self.session = session
        self.qrsig = qrsig
        self.qrPayload = qrPayload
        self.redirectSession = URLSession(
            configuration: .ephemeral,
            delegate: RedirectBlockingDelegate(),
            delegateQueue: nil
        )
    }

    // MARK: 建会话

    public static func begin() async throws -> QQPtlLoginSession {
        let session = HTTPPool.session("qq")
        let rand = String(Double.random(in: 0...1))
        let query: [String: String] = [
            "appid": QQPtlLoginConfig.appid,
            "e": "2", "l": "M", "s": "3", "d": "72", "v": "4",
            "t": rand, "daid": "383", "pt_3rd_aid": QQPtlLoginConfig.connectClientID,
            "u1": QQPtlLoginConfig.loginJump,
        ]
        let resp: HTTPResponse
        do {
            resp = try await session.get("\(QQPtlLoginConfig.ptloginHost)/ssl/ptqrshow", query: query)
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ ptqrshow")
        }

        guard let qrsig = Self.qrsig(from: resp, session: session) else {
            throw SourceError(.invalidResponse, "QQ 二维码未返回 qrsig")
        }
        let imageURL = Self.dataURL(png: resp.data)
        guard let imageURL else {
            throw SourceError(.invalidResponse, "QQ 二维码不是合法 PNG")
        }
        return QQPtlLoginSession(session: session, qrsig: qrsig, qrPayload: imageURL)
    }

    // MARK: 轮询

    public func poll() async throws -> QRLoginState {
        if cancelled { return .expired }
        let token = Self.ptqrtoken(of: qrsig)
        let query: [String: String] = [
            "u1": QQPtlLoginConfig.loginJump,
            "from_ui": "1",
            "aid": QQPtlLoginConfig.appid,
            "daid": "383",
            "pt_3rd_aid": QQPtlLoginConfig.connectClientID,
            "ptqrtoken": String(token),
        ]
        let resp: HTTPResponse
        do {
            resp = try await session.get("\(QQPtlLoginConfig.ptloginHost)/ssl/ptqrlogin",
                                          query: query, headers: ["Cookie": "qrsig=\(qrsig)"])
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ ptqrlogin")
        }
        let args = Self.ptuiArguments(resp.text)
        guard let rawCode = args.first, let code = Int(rawCode) else {
            throw SourceError(.invalidResponse, "QQ ptqrlogin 回包格式非法")
        }
        switch code {
        case 66:
            return .waiting
        case 67:
            return .scanned
        case 65:
            return .expired
        case 0:
            if cancelled { return .expired }
            guard let checkSigURL = args[safe: 2], let url = URL(string: checkSigURL) else {
                throw SourceError(.invalidResponse, "QQ ptqrlogin 缺少确认跳转地址")
            }
            let account = try await exchangeCredential(checkSigURL: url)
            confirmed = true
            return .confirmed(account)
        default:
            throw SourceError(.invalidResponse, "QQ ptqrlogin 返回未知状态码 \(code)")
        }
    }

    public func cancel() {
        cancelled = true
        confirmed = false
    }

    // MARK: 凭证兑换

    private func exchangeCredential(checkSigURL: URL) async throws -> UserAccount {
        // check_sig 302 → login_jump；图饼干由会话 cookie 罐自动留存。
        do {
            let resp = try await session.get(checkSigURL.absoluteString)
            let status = resp.statusCode
            guard (200..<400).contains(status) else {
                throw SourceError(.invalidResponse, "QQ check_sig 跳转失败（HTTP \(status)）")
            }
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ check_sig")
        }

        // authorize 表单提交；302 的 Location 必须自己读，所以用不跟随重定向的会话。
        state = Self.randomHex(16)
        let redirectURL = "\(QQPtlLoginConfig.redirect)?login_type=1&surl=https://y.qq.com/"
        let form: [String: String] = [
            "response_type": "code",
            "client_id": QQPtlLoginConfig.connectClientID,
            "redirect_uri": redirectURL,
            "scope": QQPtlLoginConfig.scope,
            "state": state,
            "switch": "", "from_ptlogin": "1", "src": "1",
            "update_auth": "1", "openapi": "1010_1030",
            "g_tk": String(Self.webGtk(pSkey: Self.graphCookie(named: "p_skey"))),
            "auth_time": String(Int(Date().timeIntervalSince1970)),
            "ui": UUID().uuidString,
        ]
        let formBody = Self.formEncoded(form)
        var authReq = URLRequest(url: URL(string: QQPtlLoginConfig.authorize)!)
        authReq.httpMethod = "POST"
        authReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let graphCookie = Self.graphCookieHeader() { authReq.setValue(graphCookie, forHTTPHeaderField: "Cookie") }
        authReq.httpBody = Data(formBody.utf8)

        let authorizeResp: URLResponse
        do {
            (_, authorizeResp) = try await redirectSession.data(for: authReq)
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ authorize")
        }
        let http = authorizeResp as? HTTPURLResponse
        guard let location = http?.value(forHTTPHeaderField: "Location") else {
            throw SourceError(.invalidResponse, "QQ authorize 未返回跳转地址")
        }
        guard let back = URL(string: location),
              let code = back.queryItems?["code"],
              let returnedState = back.queryItems?["state"],
              returnedState == state,
              !code.isEmpty, code.range(of: #"^[A-F0-9]{32}$"#, options: .regularExpression) != nil else {
            throw SourceError(.invalidResponse, "QQ authorize 回调 code/state 校验失败")
        }

        // musicu QQLogin 换凭证。
        let comm: [String: Any] = ["g_tk": 5381, "platform": "yqq", "ct": 24, "cv": 0]
        let body: [String: Any] = [
            "comm": comm,
            "req": ["module": "QQConnectLogin.LoginServer", "method": "QQLogin", "param": ["code": code]],
        ]
        let musicuResp: HTTPResponse
        do {
            musicuResp = try await session.postJSON(QQPtlLoginConfig.musicu, json: body,
                                                    headers: ["User-Agent": "okhttp/3.14.9"])
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ QQLogin")
        }
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: musicuResp.data, options: [.fragmentsAllowed])
        } catch {
            throw SourceError(.invalidResponse, "QQ QQLogin 非 JSON 响应")
        }
        let rootDict = SourceJSON.dict(root)
        let req = SourceJSON.dict(rootDict["req"])
        let globalCode = SourceJSON.int(rootDict["code"]) ?? 0
        let requestCode = SourceJSON.int(req["code"]) ?? 0
        guard globalCode == 0, requestCode == 0 else {
            throw SourceError(.authRequired, "QQ QQLogin 被拒绝（code=\(requestCode)）")
        }
        let data = SourceJSON.dict(req["data"])
        let musickey = SourceJSON.string(data["musickey"]) ?? ""
        let musicid = SourceJSON.string(data["musicid"]) ?? SourceJSON.string(data["str_musicid"]) ?? ""
        guard !musickey.isEmpty, !musicid.isEmpty else {
            throw SourceError(.invalidResponse, "QQ QQLogin 凭证缺少 musickey/musicid")
        }

        let cookie = "uin=\(musicid); qqmusic_uin=\(musicid); qm_keyst=\(musickey); qqmusic_key=\(musickey)"
        let account = UserAccount(id: musicid, nickname: "QQ 用户 \(musicid)")
        QQClient.saveSession(cookie: cookie, account: account)
        return account
    }

    // MARK: 取值 / 算法

    private static func qrsig(from resp: HTTPResponse, session: HTTPSession) -> String? {
        if let setCookie = resp.headers["Set-Cookie"] ?? resp.headers["set-cookie"],
           let value = cookieValue(named: "qrsig", in: setCookie) {
            return value
        }
        if let header = session.cookieHeader(for: URL(string: QQPtlLoginConfig.ptloginHost)!) {
            return cookieValue(named: "qrsig", in: header)
        }
        return nil
    }

    private static func cookieValue(named name: String, in header: String) -> String? {
        for entry in header.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == name {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func graphCookie(named name: String) -> String {
        graphCookieHeader().flatMap { cookieValue(named: name, in: $0) } ?? ""
    }

    private static func graphCookieHeader() -> String? {
        guard let url = URL(string: "https://graph.qq.com") else { return nil }
        // 复用登录会话的 cookie 罐；此处只读取图饼干名，不持久化到 UserDefaults。
        return HTTPPool.session("qq").cookieHeader(for: url)
    }

    /// ptqrtoken：hash33，初值 0。
    static func ptqrtoken(of qrsig: String) -> Int {
        var result = 0
        for scalar in qrsig.unicodeScalars {
            result &+= (result << 5) + Int(scalar.value)
        }
        return result & 0x7fffffff
    }

    /// 网页 g_tk：hash33，初值 5381，由 p_skey 计算。
    static func webGtk(pSkey: String) -> Int {
        var result = 5381
        for scalar in pSkey.unicodeScalars {
            result &+= (result << 5) + Int(scalar.value)
        }
        return result & 0x7fffffff
    }

    private static func randomHex(_ length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func dataURL(png data: Data) -> String? {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.count >= 32, data.count <= 4096,
              data.prefix(8).elementsEqual(signature) else { return nil }
        return "data:image/png;base64,\(data.base64EncodedString())"
    }

    private static func formEncoded(_ form: [String: String]) -> String {
        form.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }

    /// 解析 `ptuiCB('a','b','url',…)` 的单引号字符串参数。
    static func ptuiArguments(_ body: String) -> [String] {
        let pattern = "'((?:[^'\\\\]|\\\\.)*)'"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(body.startIndex..., in: body)
        return regex.matches(in: body, range: range).compactMap { (match: NSTextCheckingResult) -> String? in
            guard let r = Range(match.range(at: 1), in: body) else { return nil }
            return unescape(String(body[r]))
        }
    }

    private static func unescape(_ text: String) -> String {
        var result = ""
        var i = text.makeIterator()
        while let ch = i.next() {
            guard ch == "\\" else { result.append(ch); continue }
            guard let esc = i.next() else { result.append(ch); continue }
            switch esc {
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "\\", "'": result.append(esc)
            case "x", "u":
                var hex = ""
                for _ in 0..<(esc == "x" ? 2 : 4) { if let h = i.next() { hex.append(h) } }
                if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                    result.append(Character(scalar))
                }
            default: result.append(esc)
            }
        }
        return result
    }
}

/// 不跟随 HTTP 重定向的会话代理：保留 authorize 302 的 Location 供解析 code。
private final class RedirectBlockingDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension URL {
    var queryItems: [String: String]? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.reduce(into: [:]) {
            $0[$1.name] = $1.value
        }
    }
}
