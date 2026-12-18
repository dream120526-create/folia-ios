import Foundation
import SwiftUI
import UIKit
import CoreGraphics

// MARK: - 流光 classic 渲染器（对齐上游 classic/Visualizer.tsx + GlowWord.tsx + glowWordVariants.ts + glowWordOverlap.ts）
// 三态 waiting/active/passed：入场收拢淡入、当前词放大发光、已唱词余辉漂移；整行呼吸浮动。
// avoidOverlap：相邻词按真实包络 reach 补间距，行间距按上下伸出量撑开。

private final class ClassicWordState {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rotation: CGFloat = 0
    var scale: CGFloat = 1
    var bodyAlpha: Double = 0
    var glowAlpha: Double = 0
    var activeMix: Double = 0
    var blur: Double = 10
}

@MainActor
public final class ClassicRenderer: VisualizerRenderHost {

    private var tuning: ClassicTuning = .default
    private var states: [Int: ClassicWordState] = [:]
    private var activeLineKey: String?
    private var lastDt: Double = 1.0 / 60.0

    public init() { super.init(mode: .classic) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    public override var defaultTuning: [String: JSONValue] { ClassicTuning.default.asJSON }

    public override func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(ClassicSettingsPanel(binding: tuning))
    }

    public override func draw(input: VisualizerInput, dt: Double) {
        lastDt = dt
        tuning = ClassicTuning.resolve(
            VisualizerTuningStore.shared.tuning(for: .classic, defaults: defaultTuning))
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let input = currentInput
        let theme = input.theme
        let time = input.currentTime
        let lines = input.lines

        guard let activeLine = lines[safe: input.currentLineIndex] else {
            drawEmpty(ctx, rect: rect, input: input)
            return
        }
        let lineKey = "\(activeLine.startTime)-\(activeLine.fullText)"
        if lineKey != activeLineKey {
            activeLineKey = lineKey
            states.removeAll()
        }

        let profile = GlowWordTiming.resolveProfile(line: activeLine)
        let hints = buildLineRenderHints(activeLine)

        // 字号：clamp(2.25rem, 6vw, 4.5rem)，1rem = 16pt（对齐上游 mainFontSize）
        let viewportWidth = rect.width
        let lineFontScale = input.lyricsFontScale
        let minPt = 2.25 * 16 * lineFontScale
        let preferredPt = 6 * viewportWidth / 100 * lineFontScale
        let maxPt = 4.5 * 16 * lineFontScale
        let fontSize = Swift.min(Swift.max(preferredPt, minPt), maxPt)
        let font = WordPainter.font(theme: theme, size: fontSize)

        // 配置生成（确定性种子 = 行开始时刻，对齐上游 wordConfigs）
        let seed = activeLine.startTime
        let intensity = theme.animationIntensity
        let isChaotic = intensity == "chaotic"
        let isCalm = intensity == "calm"
        let baseSpread: Double = isChaotic ? 60 : isCalm ? 0 : 20
        let baseRotate = isChaotic ? 30 : isCalm ? 0 : 5
        let isInterlude = activeLine.fullText == lyricInterludeFullText

        func random(seedValue: Double, offset: Double) -> Double {
            let x = sin(seedValue + offset) * 10000
            return x - floor(x)
        }

        struct WordConfig {
            var x: CGFloat; var y: CGFloat; var rotate: CGFloat; var scale: CGFloat
            var passedRotate: CGFloat
        }
        let configs: [WordConfig] = activeLine.words.enumerated().map { index, word in
            let wordSeed = seed + Double(index)
            if isInterlude {
                return WordConfig(x: 0, y: CGFloat((random(seedValue: wordSeed, offset: 2) - 0.5) * 15),
                                  rotate: 0, scale: 1.5, passedRotate: 0)
            }
            let r1 = random(seedValue: wordSeed, offset: 1)
            let r2 = random(seedValue: wordSeed, offset: 2)
            let r3 = random(seedValue: wordSeed, offset: 3)
            let r4 = random(seedValue: wordSeed, offset: 4)
            let r8 = random(seedValue: wordSeed, offset: 8)
            let scale = isChaotic ? 0.8 + r4 * 0.6 : 1.1 + r4 * 0.2
            let rotate = tuning.enableWordRotation ? (r3 - 0.5) * Double(baseRotate) * 2 : 0
            let passedRotate = tuning.enableWordRotation ? (r8 - 0.5) * 45 : 0
            return WordConfig(x: CGFloat((r1 - 0.5) * baseSpread * 2),
                              y: CGFloat((r2 - 0.5) * baseSpread * 2),
                              rotate: CGFloat(rotate), scale: CGFloat(scale), passedRotate: CGFloat(passedRotate))
        }

        // 词宽实测（CoreText/NSAttributedString，对齐 measureGlowWordWidth，不做近似）
        var widths: [CGFloat] = []
        for word in activeLine.words { widths.append(WordPainter.measure(word.text, font: font)) }

        let direction = LyricTextDirectionResolver.resolve(activeLine.fullText)
        let avoidOverlap = tuning.avoidOverlap && !tuning.useLegacyLayout
        let spacingMultiplier = tuning.wordSpacing
        let gap = 0.05 * fontSize

        let placements = configs.enumerated().map { index, config in
            GlowWordPlacement(
                width: widths[safe: index] ?? 0,
                pose: GlowWordPose(scale: config.scale, rotate: config.rotate, passedRotate: config.passedRotate),
                offset: CGPoint(x: config.x, y: config.y))
        }

        // 相邻词间距：先按放大溢出量算最小间距，avoidOverlap 时再用包络 pairGap 兜底（对齐上游 250–285 行）
        var margins = [CGFloat](repeating: gap * spacingMultiplier, count: placements.count)
        var rowReachTop: CGFloat = 0
        var rowReachBottom: CGFloat = 0

        if !tuning.useLegacyLayout {
            for index in placements.indices {
                let current = placements[index]
                let s_i = current.pose.scale * GlowWordOverlap.activeScale
                var w_next: CGFloat = 0
                var s_next: CGFloat = 1
                var x_next: CGFloat = 0
                if index + 1 < placements.count {
                    let next = placements[index + 1]
                    w_next = next.width
                    s_next = next.pose.scale * GlowWordOverlap.activeScale
                    x_next = next.offset.x
                }
                let halfOverflow_i = current.width * (s_i - 1) / 2
                let halfOverflow_next = w_next * (s_next - 1) / 2
                let xOffsetDiff = direction == .rtl ? x_next - current.offset.x : current.offset.x - x_next
                let calculatedMargin = (halfOverflow_i + halfOverflow_next + xOffsetDiff + gap) * spacingMultiplier
                let minMargin = (isChaotic ? 0.08 : 0.12) * fontSize * spacingMultiplier
                var finalMargin = max(minMargin, calculatedMargin)

                if avoidOverlap, index + 1 < placements.count {
                    let pairGap = glowWordPairGap(current, placements[index + 1],
                                                  fontSize: fontSize, direction: direction)
                    finalMargin = max(finalMargin, pairGap + gap)
                }
                margins[index] = finalMargin

                if avoidOverlap {
                    let overflow = glowWordOverflow(width: current.width, fontSize: fontSize,
                                                    pose: current.pose, offset: current.offset)
                    rowReachTop = max(rowReachTop, overflow.top)
                    rowReachBottom = max(rowReachBottom, overflow.bottom)
                }
            }
        }

        let rowGap = avoidOverlap ? ceilCg(rowReachTop + rowReachBottom) : 0
        let reachTop = avoidOverlap ? ceilCg(rowReachTop) : 0
        let lineHeight = fontSize * GlowWordOverlap.lineHeightEm

        // 换行（对齐 flex-wrap + justify-center）
        let rowMaxWidth = rect.width * 0.92
        var rows: [[Int]] = [[]]
        var rowWidth: CGFloat = 0
        for index in activeLine.words.indices {
            let w = widths[index] + (rows.last!.isEmpty ? 0 : margins[index - 1])
            if rowWidth + w > rowMaxWidth, !rows.last!.isEmpty {
                rows.append([index]); rowWidth = widths[index]
            } else {
                rows[rows.count - 1].append(index); rowWidth += w
            }
        }
        let totalHeight = CGFloat(rows.count) * lineHeight + CGFloat(max(rows.count - 1, 0)) * rowGap
        var rowTop = (rect.height - totalHeight) / 2 + reachTop

        // 整行呼吸浮动（对齐 lyricContainerFloat）
        let floatMultiplier = tuning.breathingFloatMultiplier
        let breath: (distance: Double, duration: Double)
        switch intensity {
        case "calm": breath = (10, 8.5)
        case "chaotic": breath = (18, 5.8)
        default: breath = (14, 7)
        }
        let breathY = floatMultiplier > 0 ? CGFloat(sin(2 * .pi * time / breath.duration) * breath.distance * floatMultiplier) : 0
        let breathScale = 1 + (floatMultiplier > 0 ? 0.01 * floatMultiplier * sin(2 * .pi * time / breath.duration) : 0)

        // 整行容器入场/离场（对齐 activeLineContainerMotion）
        let motion = GlowWordTiming.containerMotion(profile: profile)
        let containerAlpha = motion.animate.opacity
        let containerScale = motion.animate.scale * breathScale
        let containerBlur = motion.animate.blur

        ctx.saveGState()
        ctx.setAlpha(containerAlpha)

        for (rowIndex, row) in rows.enumerated() {
            let rowWidthTotal = row.reduce(CGFloat(0)) { partial, index in
                partial + widths[index] + (index == row.first ? 0 : margins[index - 1])
            }
            var cursorX: CGFloat = direction == .rtl
                ? (rect.width + rowWidthTotal) / 2
                : (rect.width - rowWidthTotal) / 2
            let centerY = rowTop + lineHeight * CGFloat(rowIndex) + rowGap * CGFloat(rowIndex) + lineHeight / 2 + breathY

            for index in row {
                let word = activeLine.words[index]
                let config = configs[index]
                let state = states[index] ?? ClassicWordState()
                states[index] = state

                // 三态判定（对齐 GlowWord useMotionValueEvent）
                let activeEnd = profile.map { GlowWordTiming.activeEndTime(word: word, profile: $0) }
                let status: GlowWordStatus
                if let activeEnd, time >= word.startTime - (profile?.wordLookahead ?? 0.15) && time <= activeEnd {
                    status = .active
                } else if let activeEnd, time > activeEnd {
                    status = .passed
                } else {
                    status = .waiting
                }

                // 目标值（对齐 buildGlowWordLayoutVariants / glowWordBodyVariants）
                var targetX = config.x
                var targetY = config.y
                var targetRotation = config.rotate
                var targetScale: CGFloat
                var targetBodyAlpha: Double
                var targetActiveMix: Double
                var targetBlur: Double
                let passedDrift = easeInOutQuad(clamp((time - word.endTime) / 5, 0, 1))

                switch status {
                case .waiting:
                    targetScale = max(config.scale * 0.5, 0.5)
                    targetRotation = config.rotate + 20
                    targetBodyAlpha = 0
                    targetActiveMix = 0
                    targetBlur = 10
                case .active:
                    targetScale = config.scale * GlowWordOverlap.activeScale
                    targetRotation = config.rotate
                    targetBodyAlpha = 1
                    targetActiveMix = 1
                    targetBlur = 0
                case .passed:
                    targetScale = config.scale
                    targetRotation = config.rotate + config.passedRotate * CGFloat(passedDrift)
                    targetBodyAlpha = intensity == "chaotic" ? 0.9 : 0.82
                    targetActiveMix = 0
                    targetBlur = 0
                }

                let transformLerp = 1 - exp(-11 * lastDt)
                let visualLerp = 1 - exp(-14 * lastDt)
                state.x = mix(Double(state.x), Double(targetX), transformLerp)
                state.y = mix(Double(state.y), Double(targetY), transformLerp)
                state.rotation = mix(Double(state.rotation), Double(targetRotation), transformLerp)
                state.scale = mix(Double(state.scale), Double(targetScale), transformLerp)
                state.bodyAlpha = mix(state.bodyAlpha, targetBodyAlpha, visualLerp)
                state.activeMix = mix(state.activeMix, targetActiveMix, visualLerp)
                state.blur = mix(state.blur, targetBlur, visualLerp)

                let activeColor = WordColoring.resolveWordColor(word.text, wordColors: theme.wordColors, fallbackColor: theme.accentColor)
                let bodyColor = Color.mixColors(theme.primaryColor, activeColor, state.activeMix)
                let glowEnvelope = WordGlow.normalGlowEnvelope(time: time, reveal: hints.wordRevealMode, word: word)
                let glowRadii = WordGlow.glowRadii(reveal: hints.wordRevealMode)

                let center = CGPoint(
                    x: direction == .rtl ? cursorX - widths[index] / 2 + config.x : cursorX + widths[index] / 2 + config.x,
                    y: centerY + config.y)
                WordPainter.drawWord(in: ctx, text: word.text, font: font, center: center,
                                     scale: state.scale * containerScale, rotationDeg: state.rotation,
                                     bodyAlpha: state.bodyAlpha, color: bodyColor,
                                     glowColor: activeColor, glowIntensity: glowEnvelope,
                                     glowRadius: glowRadii, blur: state.blur)

                // 合唱涟漪（active 且副歌）
                if status == .active && activeLine.isChorus == true {
                    let progress = WordGlow.bodyMix(time: time, reveal: hints.wordRevealMode, word: word,
                                                   lineRenderEnd: hints.renderEndTime)
                    let radius = max(widths[index], fontSize) * (0.55 + progress * 0.45)
                    WordPainter.drawChorusRipple(in: ctx, center: CGPoint(x: center.x, y: center.y - fontSize * 0.42),
                                                 radius: radius, color: activeColor,
                                                 alpha: 0.45 * (1 - progress) * state.bodyAlpha)
                }

                if direction == .rtl {
                    cursorX -= widths[index] + margins[index]
                } else {
                    cursorX += widths[index] + margins[index]
                }
            }
            rowTop += lineHeight + rowGap
        }
        ctx.restoreGState()
    }

    private func drawEmpty(_ ctx: CGContext, rect: CGRect, input: VisualizerInput) {
        let font = WordPainter.font(theme: input.theme, size: 24 * input.lyricsFontScale)
        let text = "♪"
        let attr: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(css: input.theme.secondaryColor).withAlphaComponent(0.5),
        ]
        let size = NSAttributedString(string: text, attributes: attr).size()
        ctx.saveGState()
        ctx.translateBy(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2)
        NSAttributedString(string: text, attributes: attr).draw(at: .zero)
        ctx.restoreGState()
    }
}

private func ceilCg(_ value: CGFloat) -> CGFloat {
    CGFloat(ceil(Double(value)))
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
