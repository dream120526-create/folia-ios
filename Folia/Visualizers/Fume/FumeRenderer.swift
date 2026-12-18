import Foundation
import SwiftUI
import UIKit
import CoreGraphics

// MARK: - 浮名 fume 渲染器（对齐上游 fume/VisualizerFume.tsx）
// 文章式多栏歌词：相机在版面中追踪当前句；已唱按 holdRatio 留淡、未唱压暗；当前句 hero 放大发光。

@MainActor
public final class FumeRenderer: VisualizerRenderHost {

    private var tuning: FumeTuning = .default
    private var camera = FumeCameraState()
    private var article: FumeArticleLayout?
    private var layoutKey: String?
    private var nowBase: CFTimeInterval = CACurrentMediaTime()
    private var lastDt: Double = 1.0 / 60.0

    public init() { super.init(mode: .fume) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    public override var defaultTuning: [String: JSONValue] { FumeTuning.default.asJSON }

    public override func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(FumeSettingsPanel(binding: tuning))
    }

    public override func draw(input: VisualizerInput, dt: Double) {
        lastDt = dt
        tuning = FumeTuning.resolve(
            VisualizerTuningStore.shared.tuning(for: .fume, defaults: defaultTuning))
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let input = currentInput
        let theme = input.theme
        let time = input.currentTime
        let lines = input.lines

        // 布局缓存：仅几何相关输入变化时重建
        let key = "\(lines.count)-\(Int(rect.width))x\(Int(rect.height))-\(tuning.heroScale)-\(input.lyricsFontScale)-\(theme.name)"
        if key != layoutKey {
            article = FumeArticleLayoutBuilder.build(lines: lines, viewport: rect.size, theme: theme,
                                                    lyricsFontScale: input.lyricsFontScale, tuning: tuning)
            layoutKey = key
            camera.initialized = false
        }
        guard let article else { return }

        let now = (CACurrentMediaTime() - nowBase) * 1000
        FumeCamera.step(state: &camera, article: article, time: time, now: now, dt: lastDt,
                        lineIndex: input.currentLineIndex, viewport: rect.size,
                        cameraSpeed: tuning.cameraSpeed, trackingMode: tuning.cameraTrackingMode,
                        staticMode: input.staticMode, intensity: theme.animationIntensity)

        // 切歌转场（songHandoff progress）：全局交叉淡化
        let handoffAlpha = 1 - (input.songHandoff?.progress ?? 0)

        ctx.saveGState()
        ctx.setAlpha(handoffAlpha)

        // 世界→屏幕：居中相机 + 缩放
        ctx.translateBy(x: rect.width / 2, y: rect.height / 2)
        ctx.scaleBy(x: camera.scale, y: camera.scale)
        ctx.translateBy(x: -camera.x, y: -camera.y)

        for block in article.blocks {
            let status = Self.status(of: block.line, time: time)
            let alpha: Double
            switch status {
            case .active: alpha = 1
            case .passed: alpha = 0.25 + 0.75 * tuning.textHoldRatio
            case .waiting: alpha = 0.45
            }

            let heroScale = status == .active ? tuning.heroScale : 1
            let font = WordPainter.font(theme: theme, size: block.fontPx)

            for renderLine in block.renderLines {
                let center = CGPoint(x: block.x + renderLine.left + renderLine.width / 2,
                                     y: block.y + renderLine.top + block.lineHeight * 0.5)
                let activeColor = WordColoring.resolveWordColor(renderLine.text, wordColors: theme.wordColors, fallbackColor: theme.accentColor)
                let bodyColor = status == .active ? activeColor : theme.primaryColor
                let glow = status == .active ? tuning.glowIntensity : 0
                WordPainter.drawWord(in: ctx, text: renderLine.text, font: font, center: center,
                                     scale: CGFloat(heroScale), rotationDeg: 0, bodyAlpha: alpha,
                                     color: bodyColor, glowColor: activeColor, glowIntensity: glow,
                                     glowRadius: (20, 40), blur: 0)
            }
        }
        ctx.restoreGState()
    }

    private static func status(of line: LyricLine, time: Double) -> GlowWordStatus {
        let hints = buildLineRenderHints(line)
        let activeEnd = hints.wordRevealMode == .instant ? hints.renderEndTime : line.endTime
        let lookahead: Double = hints.wordRevealMode == .normal ? 0.18 : 0.045
        if time >= line.startTime - lookahead && time <= activeEnd { return .active }
        if time > activeEnd { return .passed }
        return .waiting
    }
}
