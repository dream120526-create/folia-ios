import Foundation
import QuartzCore

// MARK: - 切歌提交闸门 + 交接进度映射（对齐上游 songHandover.ts / handoffProgress.ts）
// 父层在切歌时先清空歌词、几帧后再填回；跟随 seed 直接重建的模式会对着空歌先弹词。
// 闸门把已确认的歌留在屏上，直到新歌准备好再一步提交。

public enum StageSongCommitDecision: Equatable, Sendable {
    case commit(isInstrumental: Bool)
    case watch
    case idle
}

public struct StageSongCommitInput: Equatable, Sendable {
    public var seed: String
    public var committedSeed: String
    public var lyricsSignature: String
    public var committedSignature: String
    public var isCommittedInstrumental: Bool
    public init(seed: String, committedSeed: String, lyricsSignature: String,
                committedSignature: String, isCommittedInstrumental: Bool) {
        self.seed = seed; self.committedSeed = committedSeed
        self.lyricsSignature = lyricsSignature; self.committedSignature = committedSignature
        self.isCommittedInstrumental = isCommittedInstrumental
    }
}

/// 上游 hashWordSegments：FNV-1a 折叠词边界长度（Core 侧只有词列表，折词长）。
private func hashWordSegments(_ lines: [LyricLine]) -> UInt32 {
    var hash: UInt32 = 2166136261
    func mix(_ value: UInt32) {
        hash = hash ^ value
        hash = hash &* 16777619
    }
    lines.enumerated().forEach { index, line in
        mix(UInt32(index))
        line.words.forEach { mix(UInt32($0.text.count)) }
    }
    return hash
}

/// 上游 getLyricsSignature（songHandover.ts:66-67）：空串表示「无词」，刻意区分加载中与纯器乐。
public func getStageLyricsSignature(_ lines: [LyricLine]) -> String {
    guard !lines.isEmpty else { return "" }
    return "\(lines.count)|\(lines.first?.fullText ?? "")|\(hashWordSegments(lines))"
}

/// 上游 decideSongCommit（songHandover.ts:96-133）：纯决策，便于单测。
public func decideStageSongCommit(_ input: StageSongCommitInput) -> StageSongCommitDecision {
    if input.seed == input.committedSeed {
        if input.lyricsSignature.isEmpty {
            if input.isCommittedInstrumental { return .idle }
            return .watch
        }
        if input.lyricsSignature != input.committedSignature {
            return .commit(isInstrumental: false)
        }
        return .idle
    }
    if !input.lyricsSignature.isEmpty && input.lyricsSignature != input.committedSignature {
        return .commit(isInstrumental: false)
    }
    return .watch
}

/// 上游 DEFAULT_INSTRUMENTAL_COMMIT_SECONDS / DEFAULT_READY_GRACE_MS。
public let stageInstrumentalCommitSeconds = 2.0
public let stageReadyGraceMs = 8000.0

public struct StageInstrumentalWatchState: Equatable, Sendable {
    public var sawPlaybackReset: Bool
    public var playbackTime: Double
    public var elapsedMs: Double
    public init(sawPlaybackReset: Bool, playbackTime: Double, elapsedMs: Double) {
        self.sawPlaybackReset = sawPlaybackReset; self.playbackTime = playbackTime; self.elapsedMs = elapsedMs
    }
}

/// 上游 isInstrumentalConfirmed（songHandover.ts:152-158）：绑定播放进度而非挂钟。
public func isStageInstrumentalConfirmed(_ state: StageInstrumentalWatchState) -> Bool {
    (state.sawPlaybackReset && state.playbackTime >= stageInstrumentalCommitSeconds)
        || state.elapsedMs >= stageReadyGraceMs
}

/// 上游切歌 handoff 纯映射（songHandover.ts / useVisualizerSongHandoff.ts）：
/// incoming 轨道的标题 / 艺术家 / 封面 / 主题 / 歌词 / 进度组装为 SongHandoff；
/// 当前歌与 incoming 同一首（repeat-one）时按上游语义返回 nil。
public func stageBuildIncomingHandoff(currentSeed: String, handoff: PlaybackHandoff,
                                       theme: Theme) -> SongHandoff? {
    let incoming = handoff.incomingSong
    guard incoming.uid != currentSeed else { return nil }
    let lines = handoff.incomingLyrics?.lines ?? []
    let incomingTheme = handoff.incomingTheme ?? theme
    var index = -1
    for (i, line) in lines.enumerated() {
        if line.startTime <= handoff.incomingCurrentTime { index = i } else { break }
    }
    return SongHandoff(
        progress: max(0, min(1, handoff.progress)),
        seed: incoming.uid,
        songTitle: incoming.title,
        songArtist: incoming.artistNames,
        coverUrl: incoming.coverUrl,
        theme: incomingTheme,
        lines: lines,
        currentTime: handoff.incomingCurrentTime,
        currentLineIndex: index)
}

// MARK: - 交接进度曲线（对齐 handoffProgress.ts）

private func stageClamp01(_ value: Double) -> Double { max(0, min(1, value)) }

/// 上游 progressSince（handoffProgress.ts:13-15）：从中途跟随交接，仍走完整曲线。
public func stageProgressSince(value: Double, start: Double) -> Double {
    start >= 1 ? 1 : stageClamp01((value - start) / (1 - start))
}

/// 上游 mapTrackHandoffProgress（:18-32）：峰值速度曲线，50% 对齐音频 crossover。
public func mapStageTrackHandoffProgress(timeProgress: Double, crossover: Double) -> Double {
    let safeProgress = stageClamp01(timeProgress)
    let safeCrossover = stageClamp01(crossover)
    let crossoverAligned: Double
    if safeCrossover <= 0 || safeCrossover >= 1 {
        crossoverAligned = safeProgress
    } else if safeProgress <= safeCrossover {
        crossoverAligned = 0.5 * safeProgress / safeCrossover
    } else {
        crossoverAligned = 0.5 + 0.5 * (safeProgress - safeCrossover) / (1 - safeCrossover)
    }
    return crossoverAligned * crossoverAligned * (3 - 2 * crossoverAligned)
}

// MARK: - 有状态提交闸门（对齐 useVisualizerSongCommit）

@MainActor
public final class StageSongCommitGate {
    public private(set) var seed: String
    public private(set) var lines: [LyricLine]
    public private(set) var isInstrumental: Bool

    private var watchStart: CFTimeInterval?
    private var sawPlaybackReset = false

    public init(seed: String, lines: [LyricLine], isInstrumental: Bool = false) {
        self.seed = seed; self.lines = lines; self.isInstrumental = isInstrumental
    }

    /// 每帧评估：返回是否发生了提交（供视图触发交接动画）。
    @discardableResult
    public func evaluate(seed: String, lines: [LyricLine], playbackTime: Double) -> Bool {
        let lyricsSignature = getStageLyricsSignature(lines)
        let committedSignature = getStageLyricsSignature(self.lines)
        let decision = decideStageSongCommit(StageSongCommitInput(
            seed: seed, committedSeed: self.seed,
            lyricsSignature: lyricsSignature, committedSignature: committedSignature,
            isCommittedInstrumental: isInstrumental))

        switch decision {
        case .idle:
            return false
        case .commit(let instrumental):
            self.seed = seed
            self.lines = lines
            self.isInstrumental = instrumental
            watchStart = nil
            sawPlaybackReset = false
            return true
        case .watch:
            if watchStart == nil { watchStart = CACurrentMediaTime() }
            if !sawPlaybackReset && playbackTime < 1 { sawPlaybackReset = true }
            let elapsedMs = (watchStart.map { CACurrentMediaTime() - $0 } ?? 0) * 1000
            if isStageInstrumentalConfirmed(StageInstrumentalWatchState(
                sawPlaybackReset: sawPlaybackReset, playbackTime: playbackTime, elapsedMs: elapsedMs)) {
                self.seed = seed
                self.lines = []
                self.isInstrumental = true
                watchStart = nil
                return true
            }
            return false
        }
    }
}
