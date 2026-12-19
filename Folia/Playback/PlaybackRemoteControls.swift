import Foundation
import MediaPlayer
import UIKit

// MARK: - 锁屏 / 控制中心远程控制
// MPNowPlayingInfoCenter 上报封面、时长、进度、倍速；MPRemoteCommandCenter 接播放/暂停/上下曲/seek。

struct RemoteCommandHandlers {
    var play: () -> Void
    var pause: () -> Void
    var toggle: () -> Void
    var next: () -> Void
    var previous: () -> Void
    var seek: (Double) -> Void
}

final class PlaybackRemoteControls {

    private let commandCenter = MPRemoteCommandCenter.shared()
    private var handlers: RemoteCommandHandlers?

    /// 安装全部远程命令；重复调用先解绑旧目标。
    func install(handlers: RemoteCommandHandlers) {
        self.handlers = handlers

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            self?.handlers?.play(); return .success
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.handlers?.pause(); return .success
        }

        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.handlers?.toggle(); return .success
        }

        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.handlers?.next(); return .success
        }

        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.handlers?.previous(); return .success
        }

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            self?.handlers?.seek(position)
            return .success
        }

        commandCenter.seekForwardCommand.isEnabled = true
        commandCenter.seekForwardCommand.addTarget { [weak self] event in
            guard let self else { return .success }
            let offset = (event as? MPSeekCommandEvent)?.type == .beginSeeking ? 15.0 : 0
            self.handlers?.seek(self.currentPosition + offset)
            return .success
        }

        commandCenter.seekBackwardCommand.isEnabled = true
        commandCenter.seekBackwardCommand.addTarget { [weak self] event in
            guard let self else { return .success }
            let offset = (event as? MPSeekCommandEvent)?.type == .beginSeeking ? -15.0 : 0
            self.handlers?.seek(self.currentPosition + offset)
            return .success
        }
    }

    /// 记录当前进度，供快进/快退命令计算目标位置。
    private var currentPosition: Double = 0

    /// 刷新锁屏信息。
    func updateNowPlaying(snapshot: PlaybackSnapshot, rate: Float, artwork: UIImage?) {
        currentPosition = snapshot.positionSec
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = snapshot.song?.title ?? ""
        info[MPMediaItemPropertyArtist] = snapshot.song?.artistNames ?? ""
        info[MPMediaItemPropertyAlbumTitle] = snapshot.song?.album?.name ?? ""
        info[MPMediaItemPropertyPlaybackDuration] = snapshot.durationSec
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = snapshot.positionSec
        // 暂停时速率必须是 0：之前无论播没播都填 _rate(1.0)，控制中心会认为仍在播放。
        info[MPNowPlayingInfoPropertyPlaybackRate] = snapshot.isPlaying ? rate : 0
        info[MPNowPlayingInfoPropertyIsLiveStream] = snapshot.durationSec <= 0
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(image: artwork)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
