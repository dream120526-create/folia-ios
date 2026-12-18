import Foundation
import Combine

// MARK: - 播放契约（Playback/ 实现 PlaybackEngine；UI 只依赖本协议）

public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off, all, one
}

public struct PlaybackSnapshot: Hashable, Sendable {
    public var song: Song?
    public var isPlaying: Bool
    public var positionSec: Double
    public var durationSec: Double
    public var isBuffering: Bool
    public init(song: Song? = nil, isPlaying: Bool = false, positionSec: Double = 0,
                durationSec: Double = 0, isBuffering: Bool = false) {
        self.song = song; self.isPlaying = isPlaying; self.positionSec = positionSec
        self.durationSec = durationSec; self.isBuffering = isBuffering
    }
}

/// 播放中心：队列、倍速、音量、循环、crossfade 自动过渡。
/// 实现：Folia/Playback/PlaybackEngine.swift（AVAudioEngine 双播放器 crossfade）。
@MainActor
public protocol PlaybackControlling: AnyObject {
    var snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never> { get }
    var snapshot: PlaybackSnapshot { get }
    var queuePublisher: AnyPublisher<[Song], Never> { get }
    var queue: [Song] { get }
    var currentIndex: Int { get }
    var repeatMode: RepeatMode { get set }
    var shuffleEnabled: Bool { get set }
    /// 0.25...2.0
    var rate: Float { get set }
    /// 0...1
    var volume: Float { get set }
    /// 自动过渡秒数，0 = 关（对齐上游 automix/crossfade 设置）
    var crossfadeDuration: Double { get set }
    var preferredQuality: AudioQuality { get set }

    func play(songs: [Song], startAt index: Int)
    func play(song: Song)
    func pause()
    func resume()
    func togglePlayPause()
    func seek(to seconds: Double)
    func next()
    func previous()
    func appendToQueue(_ songs: [Song])
    func insertNext(_ songs: [Song])
    func removeFromQueue(at index: Int)
    func moveInQueue(from: Int, to: Int)
    func clearQueue()
    /// 队列里跳播
    func jump(to index: Int)
}

// MARK: - 切歌交接契约（crossfade 期间；PlaybackEngine 实现，Stage 消费）

/// 自动过渡进行中的交接状态：旧歌仍在播，新歌已进入混合。
public struct PlaybackHandoff: Sendable {
    public var incomingSong: Song
    /// 0...1，混合进度（与 crossfade 增益曲线同步）
    public var progress: Double
    public var incomingLyrics: LyricData?
    public var incomingTheme: Theme?
    public var incomingCurrentTime: Double
    public init(incomingSong: Song, progress: Double, incomingLyrics: LyricData? = nil,
                incomingTheme: Theme? = nil, incomingCurrentTime: Double = 0) {
        self.incomingSong = incomingSong; self.progress = progress
        self.incomingLyrics = incomingLyrics; self.incomingTheme = incomingTheme
        self.incomingCurrentTime = incomingCurrentTime
    }
}

/// 播放引擎可选实现：`playback as? PlaybackHandoffProviding`。无 crossfade 时恒 nil。
@MainActor
public protocol PlaybackHandoffProviding: AnyObject {
    var handoffPublisher: AnyPublisher<PlaybackHandoff?, Never> { get }
    var handoff: PlaybackHandoff? { get }
}

// MARK: - 音频分析契约（Visualizers 消费；对齐上游 AudioBands / audioPower / beatFx）

/// 频段能量 0...1（对齐上游 AudioBands 注释的频段划分）
public struct AudioBandsSnapshot: Hashable, Sendable {
    public var bass: Double      // 20-150Hz
    public var lowMid: Double    // 150-400Hz
    public var mid: Double       // 400-1200Hz
    public var vocal: Double     // 1000-3500Hz
    public var treble: Double    // 3500Hz+
    public var spectrum: [UInt8] // FFT 幅度 bins（全频谱可视化用）
    public init(bass: Double = 0, lowMid: Double = 0, mid: Double = 0,
                vocal: Double = 0, treble: Double = 0, spectrum: [UInt8] = []) {
        self.bass = bass; self.lowMid = lowMid; self.mid = mid
        self.vocal = vocal; self.treble = treble; self.spectrum = spectrum
    }
    public static let silent = AudioBandsSnapshot()
}

/// 节拍事件（对齐上游 services/beatFx：beatImpact / downbeatImpact）
public struct BeatEvent: Hashable, Sendable {
    public var timeSec: Double
    public var strength: Double     // 0...1
    public var isDownbeat: Bool
    public init(timeSec: Double, strength: Double, isDownbeat: Bool) {
        self.timeSec = timeSec; self.strength = strength; self.isDownbeat = isDownbeat
    }
}

/// 音频分析提供者：播放内核实现，60Hz 更新；歌词动画的节拍驱动。
@MainActor
public protocol AudioAnalysisProviding: AnyObject {
    var powerPublisher: AnyPublisher<Double, Never> { get }
    var bandsPublisher: AnyPublisher<AudioBandsSnapshot, Never> { get }
    var beatPublisher: AnyPublisher<BeatEvent, Never> { get }
    var power: Double { get }
    var bands: AudioBandsSnapshot { get }
}

// MARK: - 歌词服务契约（Lyrics/ 实现）

/// 歌词时钟与数据：解析 LRC/QRC/TTML、偏移、翻译/音译、跨源自动配歌词。
@MainActor
public protocol LyricProviding: AnyObject {
    var lyricPublisher: AnyPublisher<LyricData, Never> { get }
    var lyric: LyricData { get }
    /// 歌词偏移（秒，正=歌词提前）；对齐上游歌词偏移设置
    var offsetSec: Double { get set }
    /// 为当前歌曲加载歌词（本地嵌入 → 音源 → 跨源匹配）
    func loadLyrics(for song: Song) async
    /// 用户手动指定歌词（本地 .lrc 文件 / 手动搜索匹配）
    func setManualLyrics(_ data: LyricData, for song: Song)
    /// 歌词时钟（含偏移），Visualizer 输入用
    func lyricTime(playbackTime: Double) -> Double
}

// MARK: - 主题服务契约（Theme/ 实现：AI 配色 + 封面取色）

@MainActor
public protocol ThemeProviding: AnyObject {
    var themePublisher: AnyPublisher<Theme, Never> { get }
    var theme: Theme { get }
    /// 为歌曲取主题（缓存 → AI 代理接口 → 封面调色兜底），对齐上游 api/generate-theme
    func loadTheme(for song: Song) async
    /// 用户手动覆盖主题
    func setOverride(_ theme: Theme?)
}