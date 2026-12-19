import Foundation

/// Spotify 会话（Keychain）：access/refresh token、过期时间、账户资料与套餐。
///
/// 套餐语义对齐上游 session.cjs：`premium == nil` 表示本次运行还没读到套餐；
/// 套餐读失败时沿用已存值，不把付费账号记成免费。只有 Spotify 亲口答过免费才拒绝播放。
struct SpotifySession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var account: UserAccount?
    /// nil = 套餐未读到；true = 付费；false = 免费。
    var premium: Bool?
    /// 本次运行是否读到过 Spotify 亲口给出的套餐结论。
    var planKnown: Bool

    static let storageKey = "spotify.session"

    static func load() -> SpotifySession? {
        Keychain.getJSON(SpotifySession.self, for: storageKey)
    }

    func save() { Keychain.setJSON(self, for: Self.storageKey) }

    static func clear() { Keychain.delete(storageKey) }

    /// 距过期不足续期窗口即视为临期（对齐 RENEW_AHEAD_MS；timeIntervalSinceNow 为秒，阈值 ms 需 /1000）。
    var isExpiring: Bool { expiresAt.timeIntervalSinceNow < Double(SpotifyConstants.renewAheadMs) / 1000 }
}
