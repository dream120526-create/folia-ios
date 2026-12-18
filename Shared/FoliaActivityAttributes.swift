import Foundation
import ActivityKit

/// 播放 Live Activity（锁屏 + 灵动岛）。
/// 红线（指南 §6）：ContentState 必须 Codable+Hashable；新增字段必须可选带默认值；
/// activityBackgroundTint 不许 clear；数据全在 ContentState，不依赖 App Group。
@available(iOS 16.1, *)
public struct FoliaPlaybackAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        public var durationSec: Double
        public var positionSec: Double
        public var startedAt: Date?
        // 后续新增字段一律可选带默认值
        public var coverArtPath: String?

        public init(title: String, artist: String, isPlaying: Bool,
                    durationSec: Double, positionSec: Double,
                    startedAt: Date? = nil, coverArtPath: String? = nil) {
            self.title = title; self.artist = artist; self.isPlaying = isPlaying
            self.durationSec = durationSec; self.positionSec = positionSec
            self.startedAt = startedAt; self.coverArtPath = coverArtPath
        }
    }
    public var songUid: String
    public init(songUid: String) { self.songUid = songUid }
}