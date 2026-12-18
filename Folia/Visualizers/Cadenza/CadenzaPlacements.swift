import Foundation
import CoreGraphics

// MARK: - 心象 cadenza 落点（对齐上游 cadenzaPlacements.ts / cadenzaPreparedState.ts）
// 字号选择、换行宽度、强调词（hero）权重、确定性 RNG 偏移与 passed 漂移；
// 上游依赖 @chenglou/pretext 的测量/换行，iOS 侧用 CoreGraphics 测量等价实现，几何规则保持一致。

public struct CadenzaPlacement {
    public var wordIndex: Int
    public var word: LyricWord
    public var text: String
    public var color: String
    public var x: CGFloat
    public var y: CGFloat
    public var width: CGFloat
    public var height: CGFloat
    public var scale: CGFloat
    public var passedRotate: CGFloat
    public var passedDriftX: CGFloat
    public var passedDriftY: CGFloat
    public var emphasis: Double
    public var isInterlude: Bool
}

public struct CadenzaLayout {
    public var fontPx: CGFloat
    public var lineHeight: CGFloat
    public var maxWidth: CGFloat
    public var placements: [CadenzaPlacement]
}

public enum CadenzaPlacements {

    public static func chooseFontPx(viewportWidth: Double, line: LyricLine, fontScale: Double) -> CGFloat {
        let graphemeCount = splitLyricGraphemes(line.fullText).count
        let wordCount = line.words.count
        let widthBase = clamp(viewportWidth * 0.086, 34, 94)
        let lengthPenalty = graphemeCount > 12 ? min(Double(graphemeCount - 12) * 1.8, 34) : 0
        let densityPenalty = wordCount > 7 ? min(Double(wordCount - 7) * 1.5, 18) : 0
        let base = clamp(widthBase - lengthPenalty - densityPenalty, 28, 104)
        return CGFloat(clamp(base * fontScale, 24, 132))
    }

    public static func build(line: LyricLine, viewport: CGSize, theme: Theme,
                             tuning: CadenzaTuning, seed: Double) -> CadenzaLayout {
        let isInterlude = line.fullText == lyricInterludeFullText
        let fontPx = chooseFontPx(viewportWidth: viewport.width, line: line, fontScale: tuning.fontScale)
        let lineHeight = round(fontPx * (isCJKText(line.fullText) ? 1.22 : 1.1))

        let graphemeCount = splitLyricGraphemes(line.fullText).count
        let wrapCompression = graphemeCount > 12
            ? clamp(0.92 - Double(graphemeCount - 12) * 0.018, 0.62, 0.92)
            : 0.92
        let availableWidth = max(viewport.width - 48, 120)
        let minWidth = min(220, availableWidth)
        let maxWidth = CGFloat(clamp(min(Double(viewport.width) * tuning.widthRatio * wrapCompression, 820),
                                      Double(minWidth), Double(availableWidth)))

        // 强调词评分（对齐 buildEmphasisMap）
        let primary = line.words.indices.filter { line.words[$0].text.trimmingCharacters(in: .whitespaces).count > 0 }
        func score(for index: Int) -> Double {
            let word = line.words[index]
            let graphemes = max(splitLyricGraphemes(word.text).count, 1)
            let semanticWeight = isCJKText(word.text) ? 0.18 : min(Double(graphemes) * 0.08, 0.36)
            let centerBias = 1 - abs(Double(index) - (Double(primary.count - 1) / 2)) / max(Double(primary.count), 1)
            return semanticWeight + centerBias * 0.18
        }
        let heroIndex = primary.max(by: { score(for: $0) < score(for: $1) })
        var emphasisMap: [Int: Double] = [:]
        if let hero = heroIndex {
            let scoreBoost = 1 + clamp(score(for: hero) - 0.48, 0, 0.52)
            emphasisMap[hero] = 1.46 * scoreBoost
        }

        let intensity = theme.animationIntensity
        let baseMargin = intensity == "calm" ? 4 : 6
        let baseScale: Double = intensity == "chaotic" ? 1.02 : intensity == "calm" ? 1 : 1.01

        let font = WordPainter.font(theme: theme, size: fontPx)
        var placements: [CadenzaPlacement] = []

        let heroMetrics = heroIndex.map { h -> (centerX: CGFloat, centerY: CGFloat, width: CGFloat) in
            let heroWidth = WordPainter.measure(line.words[h].text, font: font)
            let heroScale = CGFloat(baseScale) * CGFloat(emphasisMap[h] ?? 1)
            return (centerX: heroWidth * heroScale / 2,
                    centerY: -heroWidth * 0.46,
                    width: heroWidth * heroScale)
        }

        for (index, word) in line.words.enumerated() {
            let emphasis = emphasisMap[index] ?? 1
            let width = max(WordPainter.measure(word.text, font: font), fontPx * 0.18)
            let scale = emphasis > 1 ? CGFloat(baseScale * emphasis) : CGFloat(baseScale)
            let height = fontPx * scale * 0.95

            let wordSeed = seed + Double(index) * 17
            func random(_ offset: Double) -> Double {
                let x = sin(wordSeed + offset) * 10000
                return x - floor(x)
            }
            let passedRotate = (CGFloat(random(3)) - 0.5) * (intensity == "chaotic" ? 20 : 12)

            let preferredX: CGFloat = emphasis > 1 ? -width / 2 : 0
            let preferredY: CGFloat = 0

            // 与 hero 的最小间距推开（对齐 minHeroSeparation）
            var chosenX = preferredX, chosenY = preferredY
            if !isInterlude, emphasis <= 1, let hero = heroMetrics {
                let wordCenterX = chosenX + width / 2
                let wordCenterY = chosenY - height * 0.46
                var dx = wordCenterX - hero.centerX
                var dy = wordCenterY - hero.centerY
                let distance = hypot(dx, dy)
                if distance < 1 { dx = chosenX >= 0 ? 1 : -1; dy = index % 2 == 0 ? -0.65 : 0.65 }
                let minSep = hero.width * 0.34 + width * 0.52 + CGFloat(baseMargin) * 2
                if distance < minSep {
                    let nd = max(hypot(dx, dy), 1)
                    let push = minSep - distance
                    chosenX += (dx / nd) * push
                    chosenY += (dy / nd) * push * 0.92
                }
            }

            let outwardX = chosenX + width / 2
            let outwardY = chosenY - height * 0.46
            let outwardLen = max(hypot(outwardX, outwardY), 1)
            let driftAmount: Double
            if isInterlude { driftAmount = 3 + random(6) * 3 }
            else if emphasis > 1 { driftAmount = 4 + random(6) * 4 }
            else if intensity == "chaotic" { driftAmount = 8 + random(6) * 9 }
            else { driftAmount = 5 + random(6) * 6 }
            let passedDriftX = outwardX / outwardLen * CGFloat(driftAmount) + CGFloat((random(7) - 0.5) * 2.4)
            let passedDriftY = outwardY / outwardLen * CGFloat(driftAmount) * 0.72 + CGFloat((random(8) - 0.5) * 2)

            let color = WordColoring.resolveWordColor(word.text, wordColors: theme.wordColors, fallbackColor: theme.accentColor)
            placements.append(CadenzaPlacement(
                wordIndex: index, word: word, text: word.text, color: color,
                x: chosenX, y: chosenY, width: width, height: height,
                scale: scale, passedRotate: passedRotate,
                passedDriftX: passedDriftX, passedDriftY: passedDriftY,
                emphasis: emphasis, isInterlude: isInterlude))
        }

        return CadenzaLayout(fontPx: fontPx, lineHeight: lineHeight,
                             maxWidth: maxWidth, placements: placements)
    }
}
