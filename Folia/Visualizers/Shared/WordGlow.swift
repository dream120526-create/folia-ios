import Foundation
import CoreGraphics
import SwiftUI

// MARK: - 逐字发光（对齐上游 wordGlow.ts / cadenzaEnvelopes.ts glow 包络）
// web 侧用 text-shadow / drop-shadow；iOS 侧等价为 CALayer/NSShadow 的半径、颜色与透明度。

/// 词发光状态（对齐 framer waiting/active/passed 三态）
public enum GlowWordStatus: String {
    case waiting, active, passed
}

public enum WordGlow {

    /// 各 reveal 模式的 [inner, outer] 光晕半径（对齐 glowRadii）
    public static func glowRadii(reveal: LyricWordRevealMode) -> (inner: Double, outer: Double) {
        switch reveal {
        case .instant: return (14, 24)
        case .fast: return (18, 32)
        case .normal: return (20, 40)
        }
    }

    /// 双环 text-shadow 描述（对齐 textShadowAt）
    public static func textShadow(color: String, inner: Double, outer: Double, alpha: Double)
        -> (color: String, inner: Double, outer: Double, alpha: Double) {
        (color: Color.colorWithAlpha(color, clamp(alpha, 0, 1)), inner: inner, outer: outer, alpha: alpha)
    }

    /// 单词发光包络：normal 模式逐字 sweep（对齐 getClassicGlowEnvelope normal 分支）
    public static func normalGlowEnvelope(time: Double, reveal: LyricWordRevealMode, word: LyricWord) -> Double {
        if reveal == .instant {
            let activeEnd = word.endTime // 行级 end 由 profile 覆盖
            if time < word.startTime || time > activeEnd { return 0 }
            let pulse = clamp((time - word.startTime) / 0.067, 0, 1)
            return keyframedGlow(pulse)
        }
        if reveal == .fast {
            let duration = max(word.endTime - word.startTime, 0.045)
            if time < word.startTime { return 0 }
            if time <= word.endTime {
                let progress = clamp((time - word.startTime) / duration, 0, 1)
                if progress < 0.14 { return easeOutCubic(progress / 0.14) }
                if progress < 0.82 { return 1 }
                return mix(1, 0.92, (progress - 0.82) / 0.18)
            }
            let fadeOut = clamp((time - word.endTime) / 0.14, 0, 1)
            return pow(1 - fadeOut, 2)
        }
        let duration = max(word.endTime - word.startTime, 0.1)
        if time < word.startTime { return 0 }
        if time <= word.endTime {
            let progress = clamp((time - word.startTime) / duration, 0, 1)
            if progress < 0.18 { return easeOutCubic(progress / 0.18) }
            if progress < 0.9 { return 1 }
            return mix(1, 0.9, (progress - 0.9) / 0.1)
        }
        let fadeOut = clamp((time - word.endTime) / 0.9, 0, 1)
        return 0.9 * pow(1 - fadeOut, 2)
    }

    /// 关键帧峰值包络（对齐 getClassicKeyframedGlow）
    public static func keyframedGlow(_ progress: Double) -> Double {
        if progress <= 0 || progress >= 1 { return 0 }
        if progress < 0.3 { return easeOutCubic(progress / 0.3) }
        return 1 - clamp((progress - 0.3) / 0.7, 0, 1)
    }

    /// 逐字（字形级）发光（对齐 getClassicCharGlow）
    public static func charGlow(time: Double, word: LyricWord, glyphIndex: Int, glyphCount: Int,
                                 glyphTimings: [LyricRuby] = []) -> Double {
        let duration = max(word.endTime - word.startTime, 0.1)
        let singleDuration = duration / max(Double(glyphCount), 1)
        let timing = glyphTimings[safe: glyphIndex]
        let charDuration = timing.map { max($0.endTime - $0.startTime, 0.001) } ?? singleDuration
        let charStartTime = timing?.startTime ?? (word.startTime + singleDuration * Double(glyphIndex))
        let animationDuration = charDuration * 6
        let elapsed = time - charStartTime
        let activeGlow = elapsed <= 0 ? 0 : keyframedGlow(elapsed / animationDuration)
        if time <= word.endTime { return activeGlow }
        let fadeOut = pow(1 - clamp((time - word.endTime) / 0.9, 0, 1), 2)
        return activeGlow * fadeOut
    }

    /// 正文混色比例（对齐 getClassicBodyMix）
    public static func bodyMix(time: Double, reveal: LyricWordRevealMode, word: LyricWord, lineRenderEnd: Double) -> Double {
        if reveal == .instant {
            if time < word.startTime { return 0 }
            return time <= lineRenderEnd ? 1 : 0
        }
        if time < word.startTime { return 0 }
        if time <= word.endTime {
            let minDuration = reveal == .fast ? 0.045 : 0.01
            let duration = max(word.endTime - word.startTime, minDuration)
            return clamp((time - word.startTime) / duration, 0, 1)
        }
        let fadeOut = clamp((time - word.endTime) / (reveal == .fast ? 0.12 : 0.8), 0, 1)
        return 1 - fadeOut
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
