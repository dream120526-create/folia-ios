import WidgetKit
import SwiftUI

// 骨架 Widget 入口：Playback 模块交付 Live Activity 完整实现时替换。
@main
struct FoliaWidgetBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 16.1, *) {
            FoliaPlaybackLiveActivity()
        }
    }
}

@available(iOS 16.1, *)
struct FoliaPlaybackLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FoliaPlaybackAttributes.self) { context in
            HStack {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                VStack(alignment: .leading) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.artist).font(.caption)
                }
                Spacer()
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.12))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "music.note")
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "music.note")
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "play.fill" : "pause.fill")
            } minimal: {
                Image(systemName: "music.note")
            }
        }
    }
}