import Foundation

// MARK: - 逐词时序（对齐上游 glowWordTiming.ts）
// 把一行的渲染提示整理成逐帧 profile，计算词的 active 结束时刻、显示时长与整行容器入场/离场。

public struct GlowWordRenderProfile {
    public var renderHints: LineRenderHints?
    public var lineRenderEndTime: Double
    public var lineTransitionMode: LyricTransitionMode
    public var wordRevealMode: LyricWordRevealMode
    public var wordLookahead: Double

    public init(renderHints: LineRenderHints?, lineRenderEndTime: Double,
                lineTransitionMode: LyricTransitionMode, wordRevealMode: LyricWordRevealMode,
                wordLookahead: Double) {
        self.renderHints = renderHints
        self.lineRenderEndTime = lineRenderEndTime
        self.lineTransitionMode = lineTransitionMode
        self.wordRevealMode = wordRevealMode
        self.wordLookahead = wordLookahead
    }
}

public enum GlowWordTiming {

    public static func resolveProfile(line: LyricLine?) -> GlowWordRenderProfile? {
        guard let line else { return nil }
        let hints = buildLineRenderHints(line)
        let reveal = hints.wordRevealMode
        let lookahead: Double
        switch reveal {
        case .instant: lookahead = 0.03
        case .fast: lookahead = 0.08
        case .normal: lookahead = 0.15
        }
        return GlowWordRenderProfile(
            renderHints: hints,
            lineRenderEndTime: hints.renderEndTime,
            lineTransitionMode: hints.lineTransitionMode,
            wordRevealMode: reveal,
            wordLookahead: lookahead)
    }

    public static func activeEndTime(word: LyricWord, profile: GlowWordRenderProfile) -> Double {
        switch profile.wordRevealMode {
        case .instant:
            return profile.lineRenderEndTime
        case .fast:
            return min(profile.lineRenderEndTime, max(word.endTime, word.startTime + 0.12))
        case .normal:
            return word.endTime
        }
    }

    public static func displayDuration(word: LyricWord, profile: GlowWordRenderProfile) -> Double {
        let activeEnd = activeEndTime(word: word, profile: profile)
        let minDuration: Double
        switch profile.wordRevealMode {
        case .instant: minDuration = 0.08
        case .fast: minDuration = 0.12
        case .normal: minDuration = 0.1
        }
        return max(activeEnd - word.startTime, minDuration)
    }

    /// 整行容器入场/离场（对齐 getGlowWordLineContainerMotion）
    public static func containerMotion(profile: GlowWordRenderProfile?) -> ContainerMotion {
        guard let profile else { return ContainerMotion() }
        switch profile.lineTransitionMode {
        case .none:
            return ContainerMotion(
                initial: MotionState(opacity: 1, scale: 1, blur: 0),
                animate: MotionState(opacity: 1, scale: 1, blur: 0),
                exit: MotionState(opacity: 0, scale: 1.02, blur: 6), exitDuration: 0.12, exitEase: .easeOut)
        case .fast:
            return ContainerMotion(
                initial: MotionState(opacity: 0.35, scale: 0.96, blur: 4),
                animate: MotionState(opacity: 1, scale: 1, blur: 0),
                exit: MotionState(opacity: 0, scale: 1.04, blur: 10),
                enterDuration: 0.16, exitDuration: 0.16, exitEase: .easeInOut)
        case .normal:
            return ContainerMotion(
                initial: MotionState(opacity: 0, scale: 0.9, blur: 10),
                animate: MotionState(opacity: 1, scale: 1, blur: 0),
                exit: MotionState(opacity: 0, scale: 1.1, blur: 20),
                exitDuration: 0.3)
        }
    }
}

public struct MotionState {
    public var opacity: Double
    public var scale: Double
    public var blur: Double
    public init(opacity: Double = 1, scale: Double = 1, blur: Double = 0) {
        self.opacity = opacity; self.scale = scale; self.blur = blur
    }
}

public enum MotionEase { case easeOut, easeInOut, linear, easeInOutCubic }

public struct ContainerMotion {
    public var initial: MotionState
    public var animate: MotionState
    public var exit: MotionState
    public var enterDuration: Double
    public var exitDuration: Double
    public var exitEase: MotionEase
    public init(initial: MotionState = MotionState(), animate: MotionState = MotionState(),
                exit: MotionState = MotionState(), enterDuration: Double = 0.16,
                exitDuration: Double = 0.3, exitEase: MotionEase = .easeOut) {
        self.initial = initial; self.animate = animate; self.exit = exit
        self.enterDuration = enterDuration; self.exitDuration = exitDuration; self.exitEase = exitEase
    }
}
