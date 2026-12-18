import Foundation

// MARK: - 播放模块装配
// 由 App 启动流程调用；装配 AppEnvironment.playback 与 .analysis，二者互相挂接。

@MainActor
enum PlaybackBootstrap {

    static func bootstrap() {
        // 预热最近播放历史（从持久化读取），UI 经 RecentPlayHistory.shared 直接消费。
        _ = RecentPlayHistory.shared
        // 预热输出路由监听，UI 经 AudioOutputRouter.shared 读取当前端口。
        _ = AudioOutputRouter.shared
        let engine = PlaybackEngine()
        let analysis = AudioAnalysisProvider()
        engine.attach(analysis: analysis)
        AppEnvironment.shared.playback = engine
        AppEnvironment.shared.analysis = analysis
    }
}
