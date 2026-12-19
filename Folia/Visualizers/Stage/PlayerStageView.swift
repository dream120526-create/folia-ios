import Foundation
import SwiftUI

// MARK: - 播放页舞台合成（固定契约：UI 模块直接嵌用）

/// 整页合成：背景层 → 视频背景层 → 歌词动画渲染器 → 样式转场覆盖。
public struct PlayerStageView: View {
    /// 点舞台任意位置时的回调（播放页用于唤回自动隐藏的 chrome）；默认不处理。
    public var onStageTap: (() -> Void)?

    public init(onStageTap: (() -> Void)? = nil) {
        self.onStageTap = onStageTap
    }

    public var body: some View {
        StageHostView(onStageTap: onStageTap)
            .ignoresSafeArea()
    }
}
