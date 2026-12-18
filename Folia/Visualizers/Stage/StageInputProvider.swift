import Foundation
import Combine

// MARK: - 舞台输入提供者（实现 VisualizerInputProviding；每帧从 AppEnvironment 读最新值）

@MainActor
public final class StageInputProvider: VisualizerInputProviding {
    public private(set) var currentInput: VisualizerInput
    private var gate: StageSongCommitGate
    private var handoff: PlaybackHandoff?
    private var handoffCancellable: AnyCancellable?

    public init() {
        gate = StageSongCommitGate(seed: "", lines: [])
        currentInput = VisualizerInput()
        subscribeHandoff()
        refresh()
    }

    /// 订阅交接信号：播放内核实现 PlaybackHandoffProviding 时提供 incoming 轨道元数据。
    private func subscribeHandoff() {
        guard let playback = AppEnvironment.shared.playback as? PlaybackHandoffProviding else { return }
        handoffCancellable = playback.handoffPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] handoff in
                self?.handoff = handoff
            }
        handoff = playback.handoff
    }

    /// 每帧由宿主调用：读取播放 / 歌词 / 主题 / 分析 / 设置，组装渲染输入。
    public func refresh() {
        let env = AppEnvironment.shared
        let snapshot = env.playback?.snapshot
        let song = snapshot?.song
        let lines = env.lyrics?.lyric.lines ?? []
        let seed = song?.uid ?? ""

        // 提交闸门：新歌未就绪前，旧歌留在屏上。
        _ = gate.evaluate(seed: seed, lines: lines, playbackTime: snapshot?.positionSec ?? 0)

        let time = env.lyrics?.lyricTime(playbackTime: snapshot?.positionSec ?? 0) ?? 0
        let currentLineIndex = resolveStageLineIndex(lines: lines, time: time)
        let theme = env.themes?.theme ?? .fallback
        let power = env.analysis?.power ?? 0
        let bands = env.analysis?.bands ?? .silent
        let handoff = buildStageHandoff(currentSong: song, currentSeed: seed,
                                        currentLines: lines, currentTime: time,
                                        currentLineIndex: currentLineIndex, theme: theme)

        currentInput = VisualizerInput(
            currentTime: time,
            duration: snapshot?.durationSec ?? 0,
            currentLineIndex: currentLineIndex,
            lines: gate.lines,
            theme: theme,
            isDaylight: env.settings.value(AppSettings.daylightTheme),
            audioPower: power,
            audioBands: bands,
            seed: seed,
            songTitle: song?.title,
            songArtist: song?.artistNames,
            songAlbum: song?.album?.name,
            coverUrl: song?.coverUrl,
            songHandoff: handoff,
            paused: !(snapshot?.isPlaying ?? false),
            staticMode: env.settings.value(AppSettings.reduceMotion),
            lyricsFontScale: env.settings.value(AppSettings.lyricsFontScale),
            showTranslation: env.settings.value(AppSettings.showTranslation),
            showRomanization: env.settings.value(AppSettings.showRomanization),
            hideTranslationSubtitle: false)
    }

    public func seekToLyric(timeSec: Double) {
        AppEnvironment.shared.playback?.seek(to: timeSec)
    }

    public func commitTuningPatch(_ patch: [String: JSONValue], mode: VisualizerMode) {
        // 契约扩展：按全局样式 id 持久化（内置 rawValue 与模组 "mod:<modId>:<styleId>" 同接口）。
        let styleID = AppEnvironment.shared.settings.value(AppSettings.visualizerMode)
        AppEnvironment.shared.tunings.patch(patch, forStyle: styleID)
    }

    private func resolveStageLineIndex(lines: [LyricLine], time: Double) -> Int {
        guard !lines.isEmpty else { return -1 }
        var index = -1
        for (i, line) in lines.enumerated() {
            if line.startTime <= time { index = i } else { break }
        }
        return index
    }

    /// 上游切歌 handoff：优先取交接中的 incoming 轨道（双标题 / 封面 / 主题 / 歌词 / 进度）。
    private func buildStageHandoff(currentSong: Song?, currentSeed: String, currentLines: [LyricLine],
                                   currentTime: Double, currentLineIndex: Int, theme: Theme) -> SongHandoff? {
        guard let held = handoff else { return nil }
        return stageBuildIncomingHandoff(currentSeed: currentSeed, handoff: held, theme: theme)
    }
}
