import Foundation

// MARK: - 三套歌词动画注册入口（对齐 VisualizersBootstrap）

@MainActor
public enum StageVisualizersBootstrap {
    /// 在 App 启动时调用：把云阶 / 镜台 / 时计注册进 VisualizerRegistry。
    public static func bootstrap() {
        let registry = VisualizerRegistry.shared
        registry.register(PartitaRenderer())
        registry.register(DioramaRenderer())
        registry.register(PendoloRenderer())
    }
}
