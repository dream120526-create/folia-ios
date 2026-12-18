import Foundation

// MARK: - 在线音源装配

/// 向 `SourceRegistry.shared` 注册五个在线音源：
/// netease / bodian / ytm / spotify / appleMusic。
enum OnlineSourcesBootstrap {
    @MainActor
    static func bootstrap() {
        let registry = SourceRegistry.shared
        registry.register(NeteaseSource())
        registry.register(BodianSource())
        registry.register(YTMSource())
        registry.register(SpotifySource())
        registry.register(AppleMusicSource())
    }
}
