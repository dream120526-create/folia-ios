import Foundation

/// YouTube Music 网页会话（Keychain）：Cookie 头即账号凭据；账户资料由账号接口回填。
struct YTMSession: Codable, Equatable {
    var cookie: String
    var account: UserAccount?

    static let storageKey = "ytm.session"

    static func load() -> YTMSession? {
        Keychain.getJSON(YTMSession.self, for: storageKey)
    }

    func save() { Keychain.setJSON(self, for: Self.storageKey) }

    static func clear() { Keychain.delete(storageKey) }
}
