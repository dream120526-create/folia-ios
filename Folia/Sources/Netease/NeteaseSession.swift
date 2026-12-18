import Foundation

/// 网易云登录态持久化（Keychain）。Cookie 字典为服务端下发的会话凭据，不落地 UserDefaults。
struct NeteaseSession: Codable, Equatable {
    var cookies: [String: String]
    var account: UserAccount?

    static let storageKey = "netease.session"

    static func load() -> NeteaseSession {
        Keychain.getJSON(NeteaseSession.self, for: storageKey) ?? NeteaseSession(cookies: [:], account: nil)
    }

    func save() { Keychain.setJSON(self, for: Self.storageKey) }

    static func clear() { Keychain.delete(storageKey) }

    var cookieHeader: String? {
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    var csrfToken: String? { cookies["__csrf"] }

    /// 合并响应里的 Set-Cookie（支持 `name=value; ...` 形式）
    mutating func apply(setCookieHeaders: [String]) {
        for header in setCookieHeaders {
            let pair = header.split(separator: ";", maxSplits: 1).first.map { String($0) }
            guard let pair, pair.contains("=") else { continue }
            let parts = pair.split(separator: "=", maxSplits: 1)
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { cookies[name] = value }
        }
    }
}
