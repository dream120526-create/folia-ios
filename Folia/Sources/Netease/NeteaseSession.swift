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

    /// 合并响应里的 Set-Cookie（支持单条 `name=value; ...`，也支持 URLSession 把多条合并成
    /// 逗号分隔的一整串；Expires 里的逗号不会误切，因为其后不是 `name=` 形态）。
    mutating func apply(setCookieHeaders: [String]) {
        for header in setCookieHeaders {
            for segment in Self.splitCombined(header) {
                // 逐段扫描：既能吃掉 Set-Cookie 里的 Path/Expires 属性，也能解析 JSON cookie 字段里
                // 用 `; ` 拼在一起的多条 `name=value` 会话串。
                for piece in segment.split(separator: ";") {
                    let parts = piece.split(separator: "=", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
                    let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty, !Self.attributeNames.contains(name.lowercased()) else { continue }
                    cookies[name] = value
                }
            }
        }
    }

    private static let attributeNames: Set<String> = [
        "path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "priority", "version",
    ]

    private static func splitCombined(_ header: String) -> [String] {
        let ns = header as NSString
        let pattern = #",\s*(?=[^;,=\s]+=)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [header] }
        let replaced = regex.stringByReplacingMatches(in: header, range: NSRange(location: 0, length: ns.length),
                                                      withTemplate: "\n")
        return replaced.split(separator: "\n").map { String($0) }
    }
}
