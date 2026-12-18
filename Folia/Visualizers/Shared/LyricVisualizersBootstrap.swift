import Foundation

// MARK: - 歌词 + 三套动画装配入口
// LyricVisualizersBootstrap.bootstrap()：注册 fume / classic / cadenza 渲染器，
// 并把 LyricService 装配进 AppEnvironment.shared.lyrics。

@MainActor
public enum LyricVisualizersBootstrap {

    public static func bootstrap() {
        let registry = VisualizerRegistry.shared
        registry.register(FumeRenderer())
        registry.register(ClassicRenderer())
        registry.register(CadenzaRenderer())

        AppEnvironment.shared.lyrics = LyricService.shared
    }
}
