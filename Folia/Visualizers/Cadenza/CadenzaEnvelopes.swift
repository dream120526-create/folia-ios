import Foundation

// MARK: - 心象 cadenza 状态包络（对齐上游 cadenzaEnvelopes.ts）

public struct CadenzaLineTiming {
    public var renderHints: LineRenderHints?
    public var lineRenderEndTime: Double
    public var wordRevealMode: LyricWordRevealMode
    public var lastWordEndTime: Double
    public var linePassHold: Double
    public var enterDuration: Double
    public var exitDuration: Double
}

public enum CadenzaEnvelopes {

    public static func resolveLineTiming(_ line: LyricLine) -> CadenzaLineTiming {
        let hints = buildLineRenderHints(line)
        let reveal = hints.wordRevealMode
        let lastWordEnd = line.words.last?.endTime ?? line.endTime
        let rawDuration = max(line.endTime - line.startTime, 0)
        let timing = transitionTiming(rawDuration: rawDuration, mode: hints.lineTransitionMode, reveal: reveal)
        return CadenzaLineTiming(
            renderHints: hints,
            lineRenderEndTime: hints.renderEndTime,
            wordRevealMode: reveal,
            lastWordEndTime: lastWordEnd,
            linePassHold: timing.linePassHold,
            enterDuration: timing.enterDuration,
            exitDuration: timing.exitDuration)
    }

    private static func transitionTiming(rawDuration: Double, mode: LyricTransitionMode,
                                        reveal: LyricWordRevealMode)
        -> (enterDuration: Double, exitDuration: Double, linePassHold: Double) {
        if mode == .none { return (0, 0, 0) }
        if mode == .fast {
            return (clamp(rawDuration * 0.45, 0.045, 0.06),
                    clamp(rawDuration * 0.22, 0.03, 0.04),
                    reveal == .instant ? 0 : 0.03)
        }
        let enter = min(0.42, max(0.22, max(rawDuration, 0.12) * 0.34))
        let exit = min(0.32, max(0.18, max(rawDuration, 0.12) * 0.18))
        return (enter, exit, reveal == .instant ? 0 : 0.06)
    }

    public static func status(time: Double, timing: CadenzaLineTiming, word: LyricWord) -> GlowWordStatus {
        let lookahead: Double
        switch timing.wordRevealMode {
        case .fast: lookahead = 0.045
        case .instant: lookahead = 0
        case .normal: lookahead = 0.18
        }
        let activeEnd = timing.wordRevealMode == .instant ? timing.lineRenderEndTime : word.endTime
        if time >= word.startTime - lookahead && time <= activeEnd { return .active }
        if time > activeEnd { return .passed }
        return .waiting
    }

    public static func progress(time: Double, timing: CadenzaLineTiming, word: LyricWord) -> Double {
        if timing.wordRevealMode == .instant { return time < word.startTime ? 0 : 1 }
        let minDuration: Double = timing.wordRevealMode == .fast ? 0.045 : 0.01
        let duration = max(word.endTime - word.startTime, minDuration)
        return clamp((time - word.startTime) / duration, 0, 1)
    }

    public static func glowEnvelope(time: Double, timing: CadenzaLineTiming, word: LyricWord) -> Double {
        WordGlow.normalGlowEnvelope(time: time, reveal: timing.wordRevealMode, word: word)
    }

    public static func bodyMix(time: Double, timing: CadenzaLineTiming, word: LyricWord) -> Double {
        if timing.wordRevealMode == .instant {
            if time < word.startTime { return 0 }
            return time <= timing.lineRenderEndTime ? 1 : 0
        }
        if time < word.startTime { return 0 }
        if time <= word.endTime { return progress(time: time, timing: timing, word: word) }
        let fadeOut = clamp((time - word.endTime) / (timing.wordRevealMode == .fast ? 0.12 : 0.8), 0, 1)
        return 1 - fadeOut
    }

    public static func lineEnvelope(time: Double, line: LyricLine?, timing: CadenzaLineTiming)
        -> (opacity: Double, scale: Double, blur: Double) {
        guard let line else { return (1, 1, 0) }
        let mode = timing.renderHints?.lineTransitionMode ?? .normal
        let lineEndTime = timing.lineRenderEndTime
        let linePassStart = max(timing.lastWordEndTime, line.startTime) + timing.linePassHold

        if mode == .none { return (1, 1, 0) }

        if mode == .fast {
            let enter = timing.enterDuration, exit = timing.exitDuration
            let exitStart = max(line.startTime + enter + 0.01, linePassStart, lineEndTime - exit)
            let enterP = easeOutCubic(clamp((time - line.startTime) / enter, 0, 1))
            var opacity = mix(0.65, 1, enterP)
            var scale = mix(0.97, 1, enterP)
            var blur = mix(4, 0, enterP)
            let exitP = easeOutCubic(clamp((time - exitStart) / exit, 0, 1))
            if exitP > 0 {
                opacity = mix(opacity, 0, exitP)
                scale = mix(scale, 1.03, exitP)
                blur = max(blur, mix(0, 6, exitP))
            }
            return (clamp(opacity, 0, 1), scale, blur)
        }

        let enter = timing.enterDuration, exit = timing.exitDuration
        let preEnter = min(0.1, enter * 0.35)
        let enterP = easeOutCubic(clamp((time - (line.startTime - preEnter)) / (enter + preEnter), 0, 1))
        var opacity = mix(0, 1, enterP)
        var scale = mix(0.9, 1, enterP)
        var blur = mix(10, 0, enterP)
        let exitStart = max(linePassStart, lineEndTime - exit)
        let exitP = easeOutCubic(clamp((time - exitStart) / exit, 0, 1))
        if exitP > 0 {
            opacity *= 1 - exitP
            scale = mix(scale, 1.1, exitP)
            blur = max(blur, mix(0, 20, exitP))
        }
        return (clamp(opacity, 0, 1), scale, blur)
    }

    public static func passedDrift(time: Double, word: LyricWord) -> Double {
        if time <= word.endTime { return 0 }
        return easeInOutQuad(clamp((time - word.endTime) / 5, 0, 1))
    }
}
