import WidgetKit
import ActivityKit
import SwiftUI

// MARK: - Folia 播放 Live Activity（锁屏卡片 + 灵动岛）
// 红线（指南 §6）：ContentState 全字段 Codable+Hashable；背景 tint 不用 clear；
// 胶囊内只用 SF Symbol，不放产品图；数据全走 ContentState，不依赖 App Group。

@main
struct FoliaWidgetBundle: WidgetBundle {
    init() {}
    var body: some Widget {
        if #available(iOS 16.1, *) {
            FoliaPlaybackWidget()
        }
    }
}

@available(iOS 16.1, *)
struct FoliaPlaybackWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FoliaPlaybackAttributes.self) { context in
            FoliaLockScreenCard(state: context.state, isStale: {
                // isStale 仅 iOS 16.2+；16.1 上按未断开处理，保住 Live Activity 最低版本。
                if #available(iOS 16.2, *) { return context.isStale } else { return false }
            }())
                // iOS 26 SDK：这两个修饰符是 SwiftUI View 修饰符（iOS 16.0+），
                // 挂在锁屏内容视图上，不再是 ActivityConfiguration 的成员。
                .activityBackgroundTint(Color.black.opacity(0.12))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    FoliaIslandLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FoliaIslandTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    FoliaIslandBottom(state: context.state)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "speaker.wave.2.fill" : "pause.circle")
                    .foregroundStyle(.white)
            } compactTrailing: {
                Text(FoliaFormatting.timeLabel(state: context.state))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(.white)
            }
        }
    }
}

// MARK: - 锁屏卡片

@available(iOS 16.1, *)
private struct FoliaLockScreenCard: View {
    let state: FoliaPlaybackAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: state.isPlaying ? "speaker.wave.2.fill" : "pause.circle")
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.artist)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer()
                if isStale {
                    Text("已断开")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            FoliaProgressBar(
                position: state.positionSec,
                duration: state.durationSec,
                isPlaying: state.isPlaying
            )
        }
        .padding(12)
    }
}

// MARK: - 灵动岛展开区

@available(iOS 16.1, *)
private struct FoliaIslandLeading: View {
    let state: FoliaPlaybackAttributes.ContentState
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state.isPlaying ? "speaker.wave.2.fill" : "pause.circle")
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(state.artist)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
        }
    }
}

@available(iOS 16.1, *)
private struct FoliaIslandTrailing: View {
    let state: FoliaPlaybackAttributes.ContentState
    var body: some View {
        Text(state.isPlaying ? "播放中" : "已暂停")
            .font(.caption2)
            .foregroundStyle(.white)
    }
}

@available(iOS 16.1, *)
private struct FoliaIslandBottom: View {
    let state: FoliaPlaybackAttributes.ContentState
    var body: some View {
        VStack(spacing: 4) {
            FoliaProgressBar(
                position: state.positionSec,
                duration: state.durationSec,
                isPlaying: state.isPlaying
            )
            HStack {
                Text(FoliaFormatting.timeString(state.positionSec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(FoliaFormatting.timeString(state.durationSec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

// MARK: - 复用组件

@available(iOS 16.1, *)
private struct FoliaProgressBar: View {
    let position: Double
    let duration: Double
    let isPlaying: Bool

    private var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    var body: some View {
        ProgressView(value: fraction)
            .progressViewStyle(.linear)
            .tint(isPlaying ? .white : .white.opacity(0.5))
    }
}

@available(iOS 16.1, *)
enum FoliaFormatting {
    static func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    static func timeLabel(state: FoliaPlaybackAttributes.ContentState) -> String {
        "\(timeString(state.positionSec)) / \(timeString(state.durationSec))"
    }
}
