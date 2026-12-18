import Foundation

// MARK: - 主题服务装配

enum ThemeBootstrap {
    @MainActor
    static func bootstrap() {
        AppEnvironment.shared.themes = ThemeService()
    }
}
