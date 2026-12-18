import Foundation
import UIKit

// MARK: - 浮名 fume 文章排版（对齐上游 fumeArticleLayout.ts + fumeTextMeasure.ts chooseSingleLineFontPx）
// 多栏报纸式布局：hero 块占更大版面、body 块落最矮栏；
// densityScale 不是常量：上游对每个栏数在 [0.82, 1.42] 二分 8 轮，取文章高度最接近
// 视口高 2.45 倍的方案；字号再按"单行放得下"二分选择。

struct FumeRenderLine {
    var text: String
    var left: CGFloat
    var top: CGFloat
    var width: CGFloat
}

struct FumeBlock {
    var sourceLineIndex: Int
    var line: LyricLine
    var variant: String
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var innerWidth: CGFloat
    var fontPx: CGFloat
    var lineHeight: CGFloat
    var renderLines: [FumeRenderLine]
}

struct FumeArticleLayout {
    var blocks: [FumeBlock]
    var blockBySourceLineIndex: [Int: FumeBlock]
    var chronologicalBlocks: [FumeBlock]
    var width: CGFloat
    var height: CGFloat
    var lastChronologicalRenderEndTime: Double
}

enum FumeArticleLayoutBuilder {

    static func build(lines: [LyricLine], viewport: CGSize, theme: Theme,
                      lyricsFontScale: Double, tuning: FumeTuning) -> FumeArticleLayout? {
        guard viewport.width > 0, viewport.height > 0, !lines.isEmpty else { return nil }

        let paperWidth = clamp(max(viewport.width * 1.95, viewport.width + 520), 920, 2400)
        let viewportHeight = max(viewport.height, 240)
        let maxColumns = paperWidth >= 1120 ? 4 : paperWidth >= 760 ? 3 : paperWidth >= 500 ? 2 : 1
        let targetHeight = viewportHeight * 2.45

        // 过滤空行；确定性打乱顺序（对齐上游 seeded 排序）
        let filtered = lines.enumerated()
            .filter { _, line in line.fullText.trimmingCharacters(in: .whitespaces).count > 0 }
            .map { index, line in (index: index, line: line) }
            .sorted { a, b in
                seeded01("\(theme.name):\(a.index):\(a.line.fullText)") < seeded01("\(theme.name):\(b.index):\(b.line.fullText)")
            }

        func gapFor(_ columns: Int) -> CGFloat {
            let ratio = columns >= 4 ? 0.0065 : columns == 3 ? 0.0085 : 0.0115
            return clamp(round(paperWidth * ratio), 6, 14)
        }

        func attempt(columns: Int, densityScale: Double) -> (blocks: [FumeBlock], height: CGFloat) {
            let gap = gapFor(columns)
            let horizontalMargin = max(viewport.width * 0.86, 280)
            let verticalMargin = max(viewport.height * 0.82, 220)
            let columnWidth = (paperWidth - gap * CGFloat(columns - 1)) / CGFloat(columns)

            // 自然 hero 选择（对齐 chooseNaturalBlockVariant）
            func chooseVariant(_ line: LyricLine, index: Int, total: Int) -> String {
                let graphemeCount = splitLyricGraphemes(line.fullText).count
                if graphemeCount == 0 { return "body" }
                if line.isChorus == true && graphemeCount <= 22 { return "hero" }
                let shortEnough = graphemeCount >= 4 && graphemeCount <= 28
                let centered = abs(Double(index) - Double(total) / 2) / max(Double(total), 1)
                let random = seeded01("\(line.fullText):\(index)")
                return shortEnough && centered < 0.72 && ((index + 1) % 6 == 0 || random > 0.965) ? "hero" : "body"
            }

            var blocks: [FumeBlock] = []
            var columnHeights = [CGFloat](repeating: verticalMargin, count: columns)
            var bodyTieCursor = 0
            var heroTieCursor = 0

            for (blockIndex, entry) in filtered.enumerated() {
                let variant = chooseVariant(entry.line, index: blockIndex, total: filtered.count)
                let heroSpanColumns = variant == "hero" ? min(columns, columns <= 1 ? 1 : 2) : 1
                let heroSpanWidth = heroSpanColumns > 1
                    ? columnWidth * CGFloat(heroSpanColumns) + gap * CGFloat(heroSpanColumns - 1)
                    : paperWidth
                let blockWidth = variant == "hero"
                    ? heroSpanColumns == 1 ? paperWidth : columns == 2 ? columnWidth * 1.5 + gap * 0.5 : heroSpanWidth
                    : columnWidth
                let innerWidth = max(blockWidth, 120)

                // 字号：单行放得下的最大字号二分（对齐 chooseSingleLineFontPx）
                let chosen = chooseFontPx(text: entry.line.fullText, words: entry.line.words,
                                         innerWidth: innerWidth, variant: variant, theme: theme,
                                         lyricsFontScale: lyricsFontScale, densityScale: densityScale,
                                         heroScale: tuning.heroScale)
                let fontPx = chosen.fontPx
                let lineHeight = round(fontPx * (variant == "hero" ? 1.02 : 1.06))
                let blockGap = variant == "hero" ? max(round(lineHeight * 0.2), 6) : max(round(lineHeight * 0.08), 2)

                let linesForBlock = wrappedLines(text: entry.line.fullText, words: entry.line.words,
                                                innerWidth: innerWidth, fontPx: fontPx, theme: theme)

                var y: CGFloat = 0
                var x: CGFloat = 0
                if variant == "hero" {
                    if heroSpanColumns == 1 {
                        y = columnHeights.max() ?? verticalMargin
                        x = horizontalMargin
                        columnHeights[0] = y + lineHeight * CGFloat(linesForBlock.count) + blockGap
                    } else {
                        var bestHeight = CGFloat.infinity
                        var candidates: [Int] = []
                        for start in 0...(columns - heroSpanColumns) {
                            var covered: CGFloat = 0
                            let endCol = start + heroSpanColumns
                            for c in start..<endCol {
                                covered = max(covered, columnHeights[c])
                            }
                            if covered < bestHeight { bestHeight = covered; candidates = [start] }
                            else if covered == bestHeight { candidates.append(start) }
                        }
                        let target = candidates[heroTieCursor % max(candidates.count, 1)]
                        heroTieCursor += 1
                        y = bestHeight
                        x = horizontalMargin + CGFloat(target) * (columnWidth + gap)
                            + max((heroSpanWidth - blockWidth) * 0.5, 0)
                        let targetEndCol = target + heroSpanColumns
                        for c in target..<targetEndCol {
                            columnHeights[c] = y + lineHeight * CGFloat(linesForBlock.count) + blockGap
                        }
                    }
                } else {
                    var targetColumn = 0
                    var minHeight = columnHeights[0]
                    var candidates: [Int] = [0]
                    for c in 1..<columns {
                        let h = columnHeights[c]
                        if h < minHeight { minHeight = h; candidates = [c] }
                        else if h == minHeight { candidates.append(c) }
                    }
                    targetColumn = candidates[bodyTieCursor % max(candidates.count, 1)]
                    bodyTieCursor += 1
                    x = horizontalMargin + CGFloat(targetColumn) * (columnWidth + gap)
                    y = columnHeights[targetColumn]
                    columnHeights[targetColumn] = y + lineHeight * CGFloat(linesForBlock.count) + blockGap
                }

                var renderLines: [FumeRenderLine] = []
                for (li, text) in linesForBlock.enumerated() {
                    let font = WordPainter.font(theme: theme, size: fontPx)
                    let lw = WordPainter.measure(text, font: font)
                    let left = variant == "hero" ? max((blockWidth - lw) * 0.08, 0) : 0
                    renderLines.append(FumeRenderLine(text: text, left: left, top: CGFloat(li) * lineHeight, width: lw))
                }

                blocks.append(FumeBlock(
                    sourceLineIndex: entry.index, line: entry.line, variant: variant,
                    x: x, y: y, width: blockWidth, height: lineHeight * CGFloat(linesForBlock.count),
                    innerWidth: innerWidth, fontPx: fontPx, lineHeight: lineHeight, renderLines: renderLines))
            }

            let articleHeight = max(columnHeights.max() ?? 0, 0) + verticalMargin
            return (blocks, articleHeight)
        }

        // 栏数 × densityScale 二分：取文章高度最接近目标高度的方案（对齐上游 518–574 行）
        var bestScore = Double.infinity
        var bestColumns = maxColumns
        var bestDensity = 1.0
        for columns in stride(from: maxColumns, through: 1, by: -1) {
            var low = 0.82
            var high = 1.42
            for _ in 0..<8 {
                let densityScale = (low + high) / 2
                let layout = attempt(columns: columns, densityScale: densityScale)
                let coveragePenalty = abs(layout.height - targetHeight)
                let overflowPenalty = layout.height < targetHeight ? 0 : (layout.height - targetHeight) * 0.14
                let score = coveragePenalty + overflowPenalty
                if score < bestScore {
                    bestScore = score
                    bestColumns = columns
                    bestDensity = densityScale
                }
                if layout.height < targetHeight { low = densityScale } else { high = densityScale }
            }
        }

        let finalLayout = attempt(columns: bestColumns, densityScale: bestDensity)
        let blocks = finalLayout.blocks
        let chronological = blocks.sorted { $0.sourceLineIndex < $1.sourceLineIndex }
        var byIndex: [Int: FumeBlock] = [:]
        chronological.forEach { byIndex[$0.sourceLineIndex] = $0 }

        return FumeArticleLayout(
            blocks: blocks,
            blockBySourceLineIndex: byIndex,
            chronologicalBlocks: chronological,
            width: paperWidth + max(viewport.width * 0.86, 280) * 2.0,
            height: finalLayout.height,
            lastChronologicalRenderEndTime: chronological.last.map { lineRenderEndTime($0.line) } ?? -.infinity)
    }

    // MARK: 字号二分（对齐 chooseSingleLineFontPx）

    private static func chooseFontPx(text: String, words: [LyricWord], innerWidth: CGFloat, variant: String,
                                    theme: Theme, lyricsFontScale: Double, densityScale: Double,
                                    heroScale: Double) -> (fontPx: CGFloat, lineCount: Int) {
        let rangeLow: CGFloat = variant == "hero" ? 18 : 10
        let rangeHigh: CGFloat = variant == "hero" ? 58 : 30
        let scales = lyricsFontScale * densityScale * (variant == "hero" ? heroScale : 1)

        func wrapCount(at fontPx: CGFloat) -> Int {
            wrappedLines(text: text, words: words, innerWidth: innerWidth, fontPx: fontPx, theme: theme).count
        }

        var low = rangeLow
        var high = rangeHigh
        var best: CGFloat?
        for _ in 0..<8 {
            let candidate = (low + high) / 2 * scales
            if wrapCount(at: candidate) <= 1 {
                best = candidate
                low = (low + high) / 2
            } else {
                high = (low + high) / 2
            }
        }
        if let best {
            return (best, wrapCount(at: best))
        }
        let fallback = rangeLow * scales
        return (fallback, wrapCount(at: fallback))
    }

    // MARK: 贪心换行（对齐 layoutWithLines 的宽度折行）

    private static func wrappedLines(text: String, words: [LyricWord], innerWidth: CGFloat,
                                     fontPx: CGFloat, theme: Theme) -> [String] {
        let font = WordPainter.font(theme: theme, size: fontPx)
        let tokens: [String] = words.isEmpty ? [text] : words.map(\.text)
        var lines: [String] = []
        var current = ""
        var currentWidth: CGFloat = 0
        for token in tokens {
            let w = WordPainter.measure(token, font: font)
            let spaceWidth = current.isEmpty ? 0 : fontPx * 0.15
            if currentWidth + spaceWidth + w > innerWidth, !current.isEmpty {
                lines.append(current)
                current = token
                currentWidth = w
            } else {
                current += (current.isEmpty ? "" : " ") + token
                currentWidth += spaceWidth + w
            }
        }
        if !current.isEmpty { lines.append(current) }
        if lines.isEmpty { lines = [text] }
        return lines
    }
}
