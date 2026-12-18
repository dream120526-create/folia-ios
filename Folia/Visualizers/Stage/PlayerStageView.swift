import Foundation
import SwiftUI

// MARK: - 播放页舞台合成（固定契约：UI 模块直接嵌用）

/// 整页合成：背景层 → 视频背景层 → 歌词动画渲染器 → 样式转场覆盖。
public struct PlayerStageView: View {
    public init() {}

    public var body: some View {
        StageHostView()
            .ignoresSafeArea()
    }
}
