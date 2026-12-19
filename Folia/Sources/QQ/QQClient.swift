import Foundation

// MARK: - QQ 音乐客户端（直连 musicu.fcg）
// 匿名精简版 comm 搜歌/歌词；播放走 music.vkey.GetVkey UrlGetVkey。
// 凭据（cookie/key）一律 Keychain；不引第三方库。

enum QQKeychain {
    static let cookie = "qq.cookie"
    static let account = "qq.account"
}

public final class QQClient: @unchecked Sendable {

    private let session: HTTPSession
    private let musicu = "https://u.y.qq.com/cgi-bin/musicu.fcg"

    public init() {
        session = HTTPPool.session("qq")
    }

    public static var currentAccount: UserAccount? {
        Keychain.getJSON(UserAccount.self, for: QQKeychain.account)
    }

    public static func saveSession(cookie: String, account: UserAccount) {
        Keychain.set(cookie, for: QQKeychain.cookie)
        Keychain.setJSON(account, for: QQKeychain.account)
    }

    public static func clearSession() {
        Keychain.delete(QQKeychain.cookie)
        Keychain.delete(QQKeychain.account)
    }

    private var cookieHeader: String {
        Keychain.get(QQKeychain.cookie) ?? ""
    }

    // MARK: musicu 调用

    /// 发一个 musicu 子请求，返回 req_0.data；code 非 0 抛 SourceError。
    public func call(module: String, method: String, param: [String: Any],
                     comm: [String: Any] = QQClient.liteComm) async throws -> [String: Any] {
        let body: [String: Any] = [
            "comm": comm,
            "req_0": ["module": module, "method": method, "param": param],
        ]
        var headers: [String: String] = ["User-Agent": "okhttp/3.14.9"]
        let cookie = cookieHeader
        if !cookie.isEmpty { headers["Cookie"] = cookie }
        let resp: HTTPResponse
        do {
            resp = try await session.postJSON(musicu, json: body, headers: headers)
        } catch {
            throw SourceHTTPError.make(error, operation: "QQ \(module)")
        }
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: resp.data, options: [.fragmentsAllowed])
        } catch {
            throw SourceError(.invalidResponse, "QQ \(module): 非 JSON 响应")
        }
        let dict = SourceJSON.dict(root)
        let req0 = SourceJSON.dict(dict["req_0"])
        let globalCode = SourceJSON.int(dict["code"]) ?? 0
        let upstreamCode = SourceJSON.int(req0["code"]) ?? 0
        if globalCode != 0 || upstreamCode != 0 {
            if globalCode == 401 || upstreamCode == 401 {
                throw SourceError(.authRequired, "QQ 登录态已失效")
            }
            throw SourceError(.invalidResponse, "QQ \(module) 返回 code=\(upstreamCode)")
        }
        return SourceJSON.dict(req0["data"])
    }

    // MARK: 预置 comm

    /// 精简版匿名身份（搜歌、歌词）。
    public static let liteComm: [String: Any] = [
        "ct": 11, "cv": "1003006", "v": "1003006",
        "tmeAppID": "qqmusiclight", "nettype": "NETWORK_WIFI", "udid": "0", "uid": "0",
    ]

    /// 已登录用户的 comm：在 liteComm 基础上写入 uin/uid（部分 musicasset 接口校验 comm.uid 与 cookie.uin 一致）
    /// 以及 authst（Cookie 里的 qm_keyst / qqmusic_key）。
    public static func authenticatedComm(for accountID: String) -> [String: Any] {
        var comm = liteComm
        comm["uin"] = accountID
        comm["uid"] = accountID
        let cookie = Keychain.get(QQKeychain.cookie) ?? ""
        for entry in cookie.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces).lowercased()
            if name == "qm_keyst" || name == "qqmusic_key" {
                let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { comm["authst"] = value }
                break
            }
        }
        return comm
    }

    /// 安卓身份（取播放链接）。
    static let androidComm: [String: Any] = [
        "ct": 11, "cv": 14090008, "v": 14090008, "uin": "0",
    ]
}
