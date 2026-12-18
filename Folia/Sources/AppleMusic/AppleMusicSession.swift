import Foundation

/// Apple Music 网页通道会话（Keychain）：developer token（JWT）、music-user-token、账户与店铺区。
struct AppleMusicSession: Codable, Equatable {
    var developerToken: String
    var musicUserToken: String
    var storefront: String
    var account: UserAccount?

    static let storageKey = "appleMusic.session"

    static func load() -> AppleMusicSession? {
        Keychain.getJSON(AppleMusicSession.self, for: storageKey)
    }

    func save() { Keychain.setJSON(self, for: Self.storageKey) }

    static func clear() { Keychain.delete(storageKey) }

    /// 网页通道可用：同时具备 developer token 与 music-user-token。
    var webChannelReady: Bool {
        !developerToken.isEmpty && !musicUserToken.isEmpty
    }
}
