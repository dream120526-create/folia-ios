import SwiftUI

// MARK: - 最近播放
// 说明：消费播放内核的跨启动最近播放历史（RecentPlayHistory.shared）。
// 历史为空时展示空态；点击曲目直接播放，可加入队列或下一首。

public struct RecentView: View {
    @EnvironmentObject private var playback: PlaybackBridge
    @ObservedObject private var history = RecentPlayHistory.shared

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if history.songs.isEmpty {
                    StateView(.empty(title: FoliaStrings.recent,
                                     subtitle: FoliaStrings.historyEmptyText,
                                     systemImage: "clock"))
                } else {
                    ForEach(history.songs, id: \.uid) { song in
                        SongRow(song: song,
                                onTap: { playback.play(song: song) },
                                onAddToQueue: { playback.appendToQueue([song]) },
                                onPlayNext: { playback.insertNext([song]) })
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(FoliaStrings.recent)
    }
}
