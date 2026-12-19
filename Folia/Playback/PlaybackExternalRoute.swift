import Foundation

// MARK: - 外部播放路线纯逻辑（不依赖 AVFoundation，便于单测）
// 对齐上游 playback.external@1：DRM 音源由音源自己的播放器出声，宿主驱动并跟随其时钟。
// 路线选择、状态映射、曲末判定均为纯函数；引擎只负责调度与转发。

public enum PlaybackExternalRoute {

    /// 音源是否提供外部播放器；nil 表示走宿主音频引擎解码路线。
    @MainActor
    public static func driver(for source: AudioSource?) -> ExternalPlaybackDriving? {
        source?.externalPlayback
    }

    /// 状态归属校验：status.songId 兼容歌曲 id 与 uid；未给 id 时不校验。
    public static func matches(status: ExternalPlaybackStatus?, song: Song) -> Bool {
        guard let sid = status?.songId, !sid.isEmpty else { return true }
        if sid == song.id || sid == song.uid { return true }
        // Apple Music 库曲目（song.id = i.xxx）与 catalogId / playParamsId 的口径差。
        if let appleId = song.data?["appleMusicId"]?.stringValue, appleId == sid { return true }
        if let playId = song.data?["playParamsId"]?.stringValue, playId == sid { return true }
        return false
    }

    /// 把外部状态映射为快照字段；归属不符或状态缺失时沿用兜底值。
    public static func snapshotFields(
        status: ExternalPlaybackStatus?,
        song: Song,
        fallbackPosition: Double,
        fallbackDuration: Double
    ) -> (isPlaying: Bool, positionSec: Double, durationSec: Double) {
        guard let status, matches(status: status, song: song) else {
            return (false, fallbackPosition, fallbackDuration)
        }
        let duration = status.durationSec > 0 ? status.durationSec : fallbackDuration
        let position = min(max(0, status.positionSec), max(duration, 0.01))
        return (status.isPlaying, position, duration)
    }

    /// 曲末判定：已到时长且未在播放（允许 0.5s 尾帧余量）。
    public static func isEnded(status: ExternalPlaybackStatus?, duration: Double) -> Bool {
        guard let status, status.durationSec > 0 else { return false }
        return !status.isPlaying && status.positionSec >= status.durationSec - 0.5
    }
}
