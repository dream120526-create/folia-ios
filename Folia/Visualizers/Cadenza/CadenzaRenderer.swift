import Foundation
import SwiftUI
import UIKit
import CoreGraphics

// MARK: - 心象 cadenza 渲染器（对齐上游 cadenza/VisualizerCadenza.tsx）
// 一行歌词的词片段按落点散布；当前词放大发光、已唱词向外漂移；整行入场/离场包络由 lineEnvelope 驱动。

private final class CadenzaWordState {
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
public final class CadenzaRenderer: VisualizerRenderHost {

    private var tuning: CadenzaTuning = .default
    private var states: [Int: CadenzaWordState] = [:]
    private var activeLineKey: String?
    private var cachedLayout: CadenzaLayout?
    private var lastDt: Double = 1.0 / 60.0

    public init() { super.init(mode: .cadenza) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    public override var defaultTuning: [String: JSONValue] { CadenzaTuning.default.asJSON }

    public override func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(CadenzaSettingsPanel(binding: tuning))
    }

    public override func draw(input: VisualizerInput, dt: Double) {
        lastDt = dt
        tuning = CadenzaTuning.resolve(
            VisualizerTuningStore.shared.tuning(for: .cadenza, defaults: defaultTuning))
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let input = currentInput
        let theme = input.theme
        let time = input.currentTime
        let lines = input.lines

        guard let activeLine = lines[safe: input.currentLineIndex] else { return }
        let lineKey = "\(activeLine.startTime)-\(activeLine.fullText)"
        if lineKey != activeLineKey {
            activeLineKey = lineKey
            states.removeAll()
            cachedLayout = nil
        }

        let timing = CadenzaEnvelopes.resolveLineTiming(activeLine)
        let layout: CadenzaLayout
        if let cached = cachedLayout {
            layout = cached
        } else {
            layout = CadenzaPlacements.build(line: activeLine, viewport: rect.size, theme: theme,
                                             tuning: tuning, seed: activeLine.startTime * 1000)
            cachedLayout = layout
        }

        let font = WordPainter.font(theme: theme, size: layout.fontPx)
        let lineHeight = layout.lineHeight

        // 换行排版：按词宽折行，行内居中（对齐 layoutWithLines 的居中排布）
        let maxWidth = layout.maxWidth
        var rows: [[Int]] = [[]]
        var rowWidth: CGFloat = 0
        let spacing = layout.fontPx * 0.18
        for index in layout.placements.indices {
            let w = layout.placements[index].width + (rows.last!.isEmpty ? 0 : spacing)
            if rowWidth + w > maxWidth, !rows.last!.isEmpty {
                rows.append([index]); rowWidth = layout.placements[index].width
            } else {
                rows[rows.count - 1].append(index); rowWidth += w
            }
        }
        let totalHeight = CGFloat(rows.count) * lineHeight
        var rowTop = (rect.height - totalHeight) / 2

        let lineEnv = CadenzaEnvelopes.lineEnvelope(time: time, line: activeLine, timing: timing)

        // 光束（beamIntensity > 0 时在 hero 后叠径向光）
        if tuning.beamIntensity > 0.01 {
            ctx.saveGState()
            let center = CGPoint(x: rect.width / 2, y: rect.height / 2)
            let radius = min(rect.width, rect.height) * 0.4
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [UIColor(css: theme.accentColor).withAlphaComponent(CGFloat(tuning.beamIntensity * 0.18)).cgColor,
                                            UIColor.clear.cgColor] as CFArray,
                                   locations: [0, 1])!
            ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0,
                                    endCenter: center, endRadius: radius, options: [])
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.setAlpha(lineEnv.opacity)

        for (rowIndex, row) in rows.enumerated() {
            let rowWidthTotal = row.reduce(CGFloat(0)) { $0 + layout.placements[$1].width } + spacing * CGFloat(row.count - 1)
            var cursorX = (rect.width - rowWidthTotal) / 2
            let centerY = rowTop + lineHeight * CGFloat(rowIndex) + lineHeight / 2

            for index in row {
                var placement = layout.placements[index]
                let state = states[index] ?? CadenzaWordState()
                states[index] = state
                let word = placement.word

                let status = CadenzaEnvelopes.status(time: time, timing: timing, word: word)
                let bodyMix = CadenzaEnvelopes.bodyMix(time: time, timing: timing, word: word)
                let glow = CadenzaEnvelopes.glowEnvelope(time: time, timing: timing, word: word)
                let drift = CadenzaEnvelopes.passedDrift(time: time, word: word)

                var targetX = placement.x
                var targetY = placement.y
                var targetRotation: CGFloat = 0
                var targetScale: CGFloat
                var targetBodyAlpha: Double
                var targetActiveMix: Double
                var targetBlur: Double

                switch status {
                case .waiting:
                    targetScale = max(placement.scale * 0.55, 0.5)
                    targetRotation = placement.passedRotate * 0.5
                    targetBodyAlpha = 0
                    targetActiveMix = 0
                    targetBlur = 10
                case .active:
                    targetScale = placement.scale
                    targetRotation = 0
                    targetBodyAlpha = 1
                    targetActiveMix = bodyMix
                    targetBlur = 0
                case .passed:
                    targetScale = placement.scale
                    targetRotation = placement.passedRotate * CGFloat(drift)
                    targetX += placement.passedDriftX * CGFloat(drift) * CGFloat(tuning.motionAmount)
                    targetY += placement.passedDriftY * CGFloat(drift) * CGFloat(tuning.motionAmount)
                    targetBodyAlpha = 0.82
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
                state.glowAlpha = mix(state.glowAlpha, glow, visualLerp)

                let bodyColor = Color.mixColors(theme.primaryColor, placement.color, state.activeMix)
                let center = CGPoint(x: cursorX + placement.width / 2 + state.x,
                                     y: centerY + state.y)
                let glowRadii = WordGlow.glowRadii(reveal: timing.wordRevealMode)
                WordPainter.drawWord(in: ctx, text: placement.text, font: font, center: center,
                                     scale: state.scale * CGFloat(lineEnv.scale), rotationDeg: state.rotation,
                                     bodyAlpha: state.bodyAlpha, color: bodyColor,
                                     glowColor: placement.color,
                                     glowIntensity: state.glowAlpha * tuning.glowIntensity,
                                     glowRadius: glowRadii, blur: state.blur)

                cursorX += placement.width + spacing
            }
            rowTop += lineHeight
        }
        ctx.restoreGState()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
