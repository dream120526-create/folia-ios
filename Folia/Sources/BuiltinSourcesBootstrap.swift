import Foundation

// MARK: - 内置音源装配（local / navidrome / kugou / qq）

/// 向 `SourceRegistry.shared` 注册四个本轮交付的内置音源。
/// 顺序：本地 → Navidrome → 酷狗 → QQ。
enum BuiltinSourcesBootstrap {
    @MainActor
    static func bootstrap() {
        let registry = SourceRegistry.shared
        registry.register(LocalAudioSource())
        registry.register(NavidromeAudioSource())
        registry.register(KugouAudioSource())
        registry.register(QQAudioSource())
    }
}
