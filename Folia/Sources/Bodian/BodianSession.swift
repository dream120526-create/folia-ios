import Foundation

/// 波点登录态（Keychain）：uid / token / 用户资料。
struct BodianSession: Codable, Equatable {
    var uid: String
    var token: String
    var user: UserAccount?

    static let storageKey = "bodian.session"

    static func load() -> BodianSession? {
        Keychain.getJSON(BodianSession.self, for: storageKey)
    }

    func save() { Keychain.setJSON(self, for: Self.storageKey) }

    static func clear() { Keychain.delete(storageKey) }
}
