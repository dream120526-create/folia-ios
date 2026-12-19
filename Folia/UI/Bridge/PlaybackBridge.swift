import Foundation
import Combine
import SwiftUI

// MARK: - 播放内核外观桥（UI 只经 PlaybackControlling 契约消费播放能力）
// 订阅 snapshot / queue 发布者；控制项读写直接转发给当前装配的播放控制器。
// 播放控制器由 PlaybackBootstrap 装配进 AppEnvironment，UI 不持有具体实现类型。

@MainActor
public final class PlaybackBridge: ObservableObject {

    private let env = AppEnvironment.shared
    private var cancellables = Set<AnyCancellable>()

    @Published public var snapshot: PlaybackSnapshot = PlaybackSnapshot()
    @Published public var queue: [Song] = []
    @Published public var currentIndex: Int = 0

    public init() {
        rebind()
    }

    /// 重订阅装配后的播放控制器（Bootstrap 晚于本对象初始化时调用）。
    public func rebind() {
        cancellables.removeAll()
        guard let playback = env.playback else { return }

        playback.snapshotPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in self?.snapshot = snap }
            .store(in: &cancellables)

        playback.queuePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] queue in
                guard let self else { return }
                self.queue = queue
                self.currentIndex = playback.currentIndex
            }
            .store(in: &cancellables)
    }

    public var playback: PlaybackControlling? { env.playback }

    public var currentSong: Song? { snapshot.song }
    public var isPlaying: Bool { snapshot.isPlaying }
    public var isBuffering: Bool { snapshot.isBuffering }

    // MARK: 控制项绑定（读写转发；无控制器时给默认值）

    public var repeatMode: RepeatMode {
        get { playback?.repeatMode ?? .off }
        set { playback?.repeatMode = newValue }
    }

    public var shuffleEnabled: Bool {
        get { playback?.shuffleEnabled ?? false }
        set { playback?.shuffleEnabled = newValue }
    }

    public var rate: Float {
        get { playback?.rate ?? 1 }
        set { playback?.rate = newValue }
    }

    public var volume: Float {
        get { playback?.volume ?? 1 }
        set { playback?.volume = newValue }
    }

    public var crossfadeDuration: Double {
        get { playback?.crossfadeDuration ?? 0 }
        set { playback?.crossfadeDuration = newValue }
    }

    public var preferredQuality: AudioQuality {
        get { playback?.preferredQuality ?? .high320 }
        set { playback?.preferredQuality = newValue }
    }

    // MARK: 歌曲过渡（automix / crossfade）透传

    private var automix: PlaybackAutomixProviding? { playback as? PlaybackAutomixProviding }

    public var transitionEnabled: Bool {
        get { automix?.transitionEnabled ?? false }
        set { automix?.transitionEnabled = newValue }
    }

    public var transitionMode: TransitionMode {
        get { automix?.transitionMode ?? .crossfade }
        set { automix?.transitionMode = newValue }
    }

    public var transitionDuration: Double {
        get { automix?.transitionDuration ?? 0 }
        set { automix?.transitionDuration = newValue }
    }

    public var transitionState: AutomixState { automix?.transitionState ?? .inactive }

    /// 设置页入口摘要：未启用 / 自动过渡（使用中·已退回淡化）/ 交叉渐入渐出 · Xs。
    public var transitionSummary: String {
        guard transitionEnabled else { return FoliaStrings.transitionStatusOff }
        switch transitionMode {
        case .automix:
            switch transitionState {
            case .active: return FoliaStrings.transitionStatusActive
            case .fallback: return FoliaStrings.transitionStatusFallback
            case .inactive: return FoliaStrings.transitionModeAutomix
            }
        case .crossfade:
            return String(format: "%@ · %.1fs",
                          FoliaStrings.transitionModeCrossfade, transitionDuration)
        }
    }

    // MARK: 播放动作

    public func play(songs: [Song], startAt index: Int = 0) {
        playback?.play(songs: songs, startAt: index)
    }

    public func play(song: Song) {
        playback?.play(song: song)
    }

    /// 防抖：手指双击/补点会在几十毫秒内触发两次 toggle，第二次会把刚起的播暂停。
    private var lastToggleAt = Date.distantPast

    public func togglePlayPause() {
        let now = Date()
        guard now.timeIntervalSince(lastToggleAt) > 0.35 else { return }
        lastToggleAt = now
        playback?.togglePlayPause()
    }

    public func pause() { playback?.pause() }
    public func resume() { playback?.resume() }

    public func seek(to seconds: Double) {
        playback?.seek(to: seconds)
    }

    public func next() { playback?.next() }
    public func previous() { playback?.previous() }

    public func appendToQueue(_ songs: [Song]) {
        playback?.appendToQueue(songs)
    }

    public func insertNext(_ songs: [Song]) {
        playback?.insertNext(songs)
    }

    public func removeFromQueue(at index: Int) {
        playback?.removeFromQueue(at: index)
    }

    public func moveInQueue(from: Int, to: Int) {
        playback?.moveInQueue(from: from, to: to)
    }

    public func clearQueue() {
        playback?.clearQueue()
    }

    public func jump(to index: Int) {
        playback?.jump(to: index)
    }
}
