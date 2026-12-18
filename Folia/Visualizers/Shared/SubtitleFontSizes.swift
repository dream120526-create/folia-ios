import Foundation

// MARK: - 字幕字号（对齐上游 subtitleFontSizes.ts，唯一字号来源）
// 上游为 clamp(min rem, preferred vw, max rem)；iOS 以 1rem = 16pt 换算，vw 按视口宽度解析。

public struct SubtitleFontSizes {
    public var translationPt: Double
    public var upcomingPt: Double
}

public enum SubtitleFontSizesResolver {
    private static let remPt: Double = 16

    public static func resolve(lyricsFontScale: Double, viewportWidth: Double) -> SubtitleFontSizes {
        let scale = lyricsFontScale.isFinite && lyricsFontScale > 0 ? lyricsFontScale : 1
        let vw = viewportWidth > 0 ? viewportWidth / 100 : 3.75

        func clampSize(minRem: Double, preferredVw: Double, maxRem: Double) -> Double {
            let minPt = minRem * remPt * scale
            let preferredPt = preferredVw * vw * scale
            let maxPt = maxRem * remPt * scale
            return Swift.min(Swift.max(preferredPt, minPt), maxPt)
        }

        return SubtitleFontSizes(
            translationPt: clampSize(minRem: 1.125, preferredVw: 2.6, maxRem: 1.25),
            upcomingPt: clampSize(minRem: 0.875, preferredVw: 2.0, maxRem: 1.0))
    }
}
