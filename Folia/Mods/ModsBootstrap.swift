import Foundation

// MARK: - 模组运行时装配

enum ModsBootstrap {
    @MainActor
    static func bootstrap() {
        AppEnvironment.shared.modRuntime = ModRuntime()
    }
}
