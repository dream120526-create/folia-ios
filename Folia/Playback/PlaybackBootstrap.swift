import Foundation
import Combine

// MARK: - 播放模块装配
// 由 App 启动流程调用；装配 AppEnvironment.playback 与 .analysis，二者互相挂接。

@MainActor
enum PlaybackBootstrap {

    private static var cancellables = Set<AnyCancellable>()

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

        // 切歌时加载歌词与主题：之前 loadLyrics/loadTheme 全仓没有调用点，
        // 六套歌词渲染器永远空词、主题永远 fallback。
        cancellables.removeAll()
        engine.snapshotPublisher
            .map { $0.song?.uid }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { uid in
                guard let uid, let song = engine.snapshot.song, song.uid == uid else { return }
                Task { @MainActor in
                    await AppEnvironment.shared.lyrics?.loadLyrics(for: song)
                    await AppEnvironment.shared.themes?.loadTheme(for: song)
                }
            }
            .store(in: &cancellables)
    }
}
