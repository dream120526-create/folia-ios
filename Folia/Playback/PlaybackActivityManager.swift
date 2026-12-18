import Foundation
import ActivityKit

// MARK: - Live Activity 生命周期管理（主 App 侧）
// 红线（指南 §6）：ContentState 全字段 Codable+Hashable；新字段可选带默认值；
// request 只在前台调用；数据全走 ContentState，不依赖 App Group；背景 tint 不用 clear。

@available(iOS 16.1, *)
final class PlaybackActivityManager {

    private var activity: Activity<FoliaPlaybackAttributes>?
    private var currentSongUid: String?

    /// 开始或更新活动；切歌时旧属性已固定，需要重建活动。
    func startOrUpdate(song: Song, snapshot: PlaybackSnapshot) {
        if let currentSongUid, currentSongUid == song.uid, let activity {
            update(activity: activity, snapshot: snapshot)
            return
        }
        stop()

        let attributes = FoliaPlaybackAttributes(songUid: song.uid)
        let state = makeState(snapshot: snapshot)
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: 0.0),
                pushType: nil
            )
            self.activity = activity
            self.currentSongUid = song.uid
        } catch {
            FoliaLog.info("Activity", "request failed: \(error.localizedDescription)")
        }
    }

    func update(snapshot: PlaybackSnapshot) {
        guard let activity else { return }
        update(activity: activity, snapshot: snapshot)
    }

    func stop() {
        guard let activity else { return }
        let policy = ActivityUIDismissalPolicy.immediate
        Task {
            if #available(iOS 16.2, *) {
                await activity.end(nil, dismissalPolicy: policy)
            } else {
                await activity.end(using: nil, dismissalPolicy: policy)
            }
        }
        self.activity = nil
        self.currentSongUid = nil
    }

    private func update(activity: Activity<FoliaPlaybackAttributes>, snapshot: PlaybackSnapshot) {
        let state = makeState(snapshot: snapshot)
        Task { await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: 0.0)) }
    }

    private func makeState(snapshot: PlaybackSnapshot) -> FoliaPlaybackAttributes.ContentState {
        FoliaPlaybackAttributes.ContentState(
            title: snapshot.song?.title ?? "",
            artist: snapshot.song?.artistNames ?? "",
            isPlaying: snapshot.isPlaying,
            durationSec: snapshot.durationSec,
            positionSec: snapshot.positionSec,
            startedAt: Date(),
            coverArtPath: nil
        )
    }
}
