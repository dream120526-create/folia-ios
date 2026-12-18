import Foundation

// MARK: - 同步服务装配

enum SyncBootstrap {
    @MainActor
    static func bootstrap() {
        AppEnvironment.shared.sync = SyncService()
    }
}
