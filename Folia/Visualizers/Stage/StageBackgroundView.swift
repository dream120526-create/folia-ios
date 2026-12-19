import Foundation
import UIKit
import CoreGraphics
import Combine
import SwiftUI
import QuartzCore

// MARK: - 通用背景层（对齐上游 backgrounds/common/FluidBackground.tsx + GeometricBackground.tsx）
// 基底色兜底 → 封面模糊流体层 → 对角主副色 overlay 渐变 → 径向光晕 → 几何形状 / 主题图标 / 微粒 → 暗角。
// 布局只由 seed 确定性铺陈；主题图标按 theme.lyricsIcons 槽位解析（StageLucideResolver，未命中回退 Star）。

private enum StageShapeType: String, Sendable {
    case circle, square, triangle, cross
}

private struct StageShapeSpec: Equatable, Sendable {
    var id: Int
    var type: StageShapeType
    var iconSlot: Double?
    var initialX: Double
    var initialY: Double
    var size: Double
    var duration: Double
    var delay: Double
    var opacity: Double
    var reverse: Bool
    var filled: Bool
    var initialRotation: Double
}

private struct StageParticleSpec: Equatable, Sendable {
    var id: Int
    var size: Double
    var left: Double
    var top: Double
    var opacity: Double
    var duration: Double
    var delay: Double
}

@MainActor
public final class StageBackgroundView: UIView {
    private let baseColorLayer = CALayer()
    private let coverLayer = UIImageView()
    private let diagonalGradient = CAGradientLayer()
    private let glowGradient = CAGradientLayer()
    private let vignetteLayer = CAGradientLayer()
    private var shapeLayers: [CAShapeLayer] = []
    private var iconLayers: [CAShapeLayer] = []
    private var particleLayers: [CAShapeLayer] = []
    private var driftLayers: [CALayer] = []
    private var shapeSpecs: [StageShapeSpec] = []
    private var particleSpecs: [StageParticleSpec] = []
    private var theme: Theme = .fallback
    private var seed: String = "default"
    private var hideShapes = false
    private var disableVignette = false
    private var paused = false
    private var overlayPrimary = SIMD3<Float>(1, 1, 1)
    private var overlaySecondary = SIMD3<Float>(1, 1, 1)
    private let coverLoader = StageCoverImageLoader.shared

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func commonInit() {
        backgroundColor = .clear
        baseColorLayer.frame = bounds
        layer.addSublayer(baseColorLayer)

        coverLayer.contentMode = .scaleAspectFill
        coverLayer.clipsToBounds = true
        coverLayer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(coverLayer)

        diagonalGradient.type = .axial
        diagonalGradient.startPoint = CGPoint(x: 0, y: 0)
        diagonalGradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(diagonalGradient)

        glowGradient.type = .radial
        glowGradient.startPoint = CGPoint(x: 0.2, y: 0.2)
        glowGradient.endPoint = CGPoint(x: 0.5, y: 0.5)
        layer.addSublayer(glowGradient)

        vignetteLayer.type = .radial
        vignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignetteLayer.endPoint = CGPoint(x: 0.5, y: 0.5)
        layer.addSublayer(vignetteLayer)
    }

    public func configure(theme: Theme, seed: String, coverUrl: String?,
                          hideShapes: Bool, disableVignette: Bool, paused: Bool) {
        self.theme = theme
        self.seed = seed
        self.hideShapes = hideShapes
        self.disableVignette = disableVignette
        self.paused = paused

        coverLoader.load(coverUrl)
        coverLayer.image = coverLoader.blurred
        coverLayer.alpha = coverLoader.blurred == nil ? 0 : 0.55

        rebuildLayout()
        applyThemeColors()
        applyPauseState()
        layoutSubviews()
    }

    /// 每帧频段驱动：形状按频段缩放 [0.95, 1.45]（上游 useTransform [10,200]），图标跟 vocal。
    public func updateFrame(bands: AudioBandsSnapshot, power: Double, dt: Double) {
        let scales: [StageShapeType: Double] = [
            .circle: bandScale(bands.bass),
            .square: bandScale(bands.lowMid),
            .triangle: bandScale(bands.mid),
            .cross: bandScale(bands.treble),
        ]
        let vocalScale = bandScale(bands.vocal)
        for (spec, layer) in zip(shapeSpecs, shapeLayers) {
            let scale = scales[spec.type] ?? bandScale(power)
            // 旋转 / 漂移由外层 driftLayer 循环驱动；内层只做频段缩放（对齐上游嵌套 div 结构）。
            layer.setAffineTransform(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        }
        for layer in iconLayers {
            layer.setAffineTransform(CGAffineTransform(scaleX: CGFloat(vocalScale), y: CGFloat(vocalScale)))
        }
        dampOverlayColors(dt: dt)
    }

    private func bandScale(_ value: Double) -> Double {
        let clamped = min(1, max(0, value))
        return 0.95 + clamped * 0.5
    }

    private func rebuildLayout() {
        shapeLayers.forEach { $0.removeFromSuperlayer() }
        iconLayers.forEach { $0.removeFromSuperlayer() }
        particleLayers.forEach { $0.removeFromSuperlayer() }
        driftLayers.forEach { $0.removeFromSuperlayer() }
        shapeLayers = []; iconLayers = []; particleLayers = []; driftLayers = []
        shapeSpecs = []; particleSpecs = []

        let base = dioramaHashSeed(seed)
        let unit: (Int) -> Double = { dioramaSeededUnit(base + Double($0) * 13.17) }
        let shapeTypes: [StageShapeType] = [.circle, .square, .triangle, .cross]

        var iconSlots = 0
        for index in 0..<15 {
            var iconSlot: Double?
            if iconSlots < 6 && unit(index * 7 + 3) > 0.7 {
                iconSlot = unit(index * 7 + 5)
                iconSlots += 1
            }
            let spec = StageShapeSpec(
                id: index,
                type: shapeTypes[Int(floor(unit(index * 7 + 1) * 4)) % 4],
                iconSlot: iconSlot,
                initialX: unit(index * 7 + 2) * 100,
                initialY: unit(index * 7 + 4) * 100,
                size: 40 + unit(index * 7 + 6) * 100,
                duration: iconSlot != nil ? 20 + unit(index * 7 + 8) * 20 : 30 + unit(index * 7 + 8) * 30,
                delay: unit(index * 7 + 9) * 5,
                opacity: 0.11 + unit(index * 7 + 10) * 0.08,
                reverse: unit(index * 7 + 11) > 0.5,
                filled: unit(index * 7 + 12) < 0.3,
                initialRotation: unit(index * 7 + 13) * 360)
            shapeSpecs.append(spec)
            if !hideShapes { addShapeLayer(spec) }
        }

        for index in 0..<20 {
            let spec = StageParticleSpec(
                id: index,
                size: 1 + unit(index * 5 + 1) * 4,
                left: unit(index * 5 + 2) * 100,
                top: unit(index * 5 + 3) * 100,
                opacity: unit(index * 5 + 4) * 0.3,
                duration: 15 + unit(index * 5 + 5) * 20,
                delay: unit(index * 5 + 6) * 10)
            particleSpecs.append(spec)
            if !hideShapes { addParticleLayer(spec) }
        }
    }

    private func addShapeLayer(_ spec: StageShapeSpec) {
        let side = spec.size
        let rect = CGRect(x: 0, y: 0, width: side, height: side)

        // 外层 drift：上游 .geometric-drift 循环（漂移 + 旋转）；内层 face 只做频段缩放。
        let drift = CALayer()
        drift.bounds = rect
        drift.position = CGPoint(x: spec.initialX / 100 * bounds.width, y: spec.initialY / 100 * bounds.height)
        layer.addSublayer(drift)
        driftLayers.append(drift)

        let faceIsStroke = (spec.type == .circle || spec.type == .square) && !spec.filled
        let layer = CAShapeLayer()
        layer.bounds = rect
        layer.path = shapePath(type: spec.type, rect: rect)
        layer.fillColor = faceIsStroke ? UIColor.clear.cgColor : UIColor(css: theme.secondaryColor).cgColor
        layer.strokeColor = faceIsStroke ? UIColor(css: theme.secondaryColor).cgColor : nil
        layer.lineWidth = 1
        // 上游 icon 槽位存在时藏住盘面（GeometricBackground.tsx:168），图标在其上层淡入。
        layer.opacity = spec.iconSlot != nil ? 0 : Float(spec.opacity)
        drift.addSublayer(layer)
        shapeLayers.append(layer)

        if let slot = spec.iconSlot {
            let icons = theme.lyricsIcons ?? []
            let name: String? = icons.isEmpty ? nil : icons[Int(floor(slot * Double(icons.count))) % icons.count]
            let icon = StageLucideResolver.resolve(name: name)
            let iconLayer = CAShapeLayer()
            let iconSide = side * 0.62
            iconLayer.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
            iconLayer.path = StageLucideResolver.cgPath(icon, in: CGRect(x: 0, y: 0, width: iconSide, height: iconSide))
            iconLayer.strokeColor = UIColor(css: theme.secondaryColor).cgColor
            iconLayer.fillColor = UIColor.clear.cgColor
            iconLayer.lineWidth = 1
            iconLayer.lineCap = .round
            drift.addSublayer(iconLayer)
            iconLayers.append(iconLayer)
            attachPulseAnimation(iconLayer: iconLayer, spec: spec)
        }

        attachDriftAnimation(drift: drift, spec: spec)
    }

    private func addParticleLayer(_ spec: StageParticleSpec) {
        let particle = CAShapeLayer()
        let size = spec.size
        particle.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        particle.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: size, height: size), transform: nil)
        particle.fillColor = UIColor(css: theme.accentColor).cgColor
        particle.opacity = 0
        particle.position = CGPoint(x: spec.left / 100 * bounds.width, y: spec.top / 100 * bounds.height)
        layer.addSublayer(particle)
        layer.insertSublayer(particle, above: glowGradient)
        particleLayers.append(particle)
        attachRiseAnimation(particleLayer: particle, spec: spec)
    }

    /// 上游 geometric-drift（GeometricBackground.css:6-16）：无限线性循环，方向随 reverse 翻转；
    /// 0% 位移(-15·dir, 30·dir)、旋转 initialRotation；50% (15·dir, -30·dir)、+180°；100% 回到首帧、+360°。
    private func attachDriftAnimation(drift: CALayer, spec: StageShapeSpec) {
        let dir: CGFloat = spec.reverse ? -1 : 1
        let rot0 = CGFloat(spec.initialRotation) * .pi / 180
        let t0 = CATransform3DMakeTranslation(-15 * dir, 30 * dir, 0)
        let t1 = CATransform3DMakeTranslation(15 * dir, -30 * dir, 0)
        let t2 = CATransform3DMakeTranslation(-15 * dir, 30 * dir, 0)
        let r0 = CATransform3DMakeRotation(rot0, 0, 0, 1)
        let r1 = CATransform3DMakeRotation(rot0 + .pi, 0, 0, 1)
        let r2 = CATransform3DMakeRotation(rot0 + 2 * .pi, 0, 0, 1)
        let anim = CAKeyframeAnimation(keyPath: "transform")
        anim.values = [CATransform3DConcat(t0, r0), CATransform3DConcat(t1, r1), CATransform3DConcat(t2, r2)]
        anim.duration = spec.duration
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        anim.beginTime = CACurrentMediaTime() + spec.delay
        anim.fillMode = .backwards
        drift.add(anim, forKey: "geometricDrift")
    }

    /// 上游 geometric-pulse（GeometricBackground.css:18-26）：无限 ease-in-out，周期 duration·0.5；
    /// 透明度 0 → peak(=spec.opacity·3) → 0。
    private func attachPulseAnimation(iconLayer: CAShapeLayer, spec: StageShapeSpec) {
        let peak = spec.opacity * 3
        let anim = CAKeyframeAnimation(keyPath: "opacity")
        anim.values = [0, peak, 0]
        anim.duration = spec.duration * 0.5
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.beginTime = CACurrentMediaTime() + spec.delay
        anim.fillMode = .backwards
        iconLayer.add(anim, forKey: "geometricPulse")
    }

    /// 上游 geometric-rise（GeometricBackground.css:28-40）：无限线性循环，周期 duration；
    /// translateY 0 → -100px，透明度 0 → peak(=spec.opacity) → 0。
    private func attachRiseAnimation(particleLayer: CAShapeLayer, spec: StageParticleSpec) {
        let rise = CAKeyframeAnimation(keyPath: "transform.translation.y")
        rise.values = [0, -100, -100]
        rise.duration = spec.duration
        rise.repeatCount = .infinity
        rise.timingFunction = CAMediaTimingFunction(name: .linear)
        rise.beginTime = CACurrentMediaTime() + spec.delay
        rise.fillMode = .backwards
        particleLayer.add(rise, forKey: "geometricRise")

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, spec.opacity, 0]
        fade.duration = spec.duration
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .linear)
        fade.beginTime = CACurrentMediaTime() + spec.delay
        fade.fillMode = .backwards
        particleLayer.add(fade, forKey: "geometricRiseFade")
    }

    /// 上游暂停态（GeometricBackground.css:64-68）：所有循环在当前帧挂起，播放时续走。
    private func applyPauseState() {
        let speed: Float = paused ? 0 : 1
        for drift in driftLayers { drift.speed = speed }
        for layer in iconLayers { layer.speed = speed }
        for layer in particleLayers { layer.speed = speed }
    }

    private func shapePath(type: StageShapeType, rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        switch type {
        case .circle:
            path.addEllipse(in: rect)
        case .square:
            path.addRect(rect)
        case .triangle:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        case .cross:
            let p = rect
            path.move(to: CGPoint(x: p.minX + p.width * 0.20, y: p.minY))
            path.addLine(to: CGPoint(x: p.minX, y: p.minY + p.height * 0.20))
            path.addLine(to: CGPoint(x: p.minX + p.width * 0.30, y: p.midY))
            path.addLine(to: CGPoint(x: p.minX, y: p.minY + p.height * 0.80))
            path.addLine(to: CGPoint(x: p.minX + p.width * 0.20, y: p.maxY))
            path.addLine(to: CGPoint(x: p.midX, y: p.minY + p.height * 0.70))
            path.addLine(to: CGPoint(x: p.minX + p.width * 0.80, y: p.maxY))
            path.addLine(to: CGPoint(x: p.maxX, y: p.minY + p.height * 0.80))
            path.addLine(to: CGPoint(x: p.minX + p.width * 0.70, y: p.midY))
            path.addLine(to: CGPoint(x: p.maxX, y: p.minY + p.height * 0.20))
            path.addLine(to: CGPoint(x: p.minX + p.width * 0.80, y: p.minY))
            path.addLine(to: CGPoint(x: p.midX, y: p.minY + p.height * 0.30))
            path.closeSubpath()
        }
        return path
    }

    private func applyThemeColors() {
        baseColorLayer.backgroundColor = UIColor(css: theme.backgroundColor).withAlphaComponent(0.8).cgColor
        let primary = colorToSIMD(Color(css: theme.primaryColor))
        let secondary = colorToSIMD(Color(css: theme.secondaryColor))
        overlayPrimary = primary
        overlaySecondary = secondary

        let primarySolid = Color(css: theme.primaryColor).uiColor
        let secondarySolid = Color(css: theme.secondaryColor).uiColor
        let primaryClear = primarySolid.withAlphaComponent(0)
        let secondaryClear = secondarySolid.withAlphaComponent(0)
        diagonalGradient.colors = [primarySolid.cgColor, primaryClear.cgColor,
                                   secondaryClear.cgColor, secondarySolid.cgColor]
        diagonalGradient.locations = [0, 0.5, 0.5, 1]
        diagonalGradient.opacity = 0.4

        let accent = Color(css: theme.accentColor).uiColor
        glowGradient.colors = [accent.withAlphaComponent(0.33).cgColor,
                               accent.withAlphaComponent(0).cgColor]
        glowGradient.locations = [0, 1]
        glowGradient.opacity = 0.52

        vignetteLayer.isHidden = disableVignette
        vignetteLayer.colors = [UIColor.black.withAlphaComponent(0).cgColor,
                                UIColor.black.withAlphaComponent(0.6).cgColor]
        vignetteLayer.locations = [0.4, 1]
    }

    private func dampOverlayColors(dt: Double) {
        let targetPrimary = colorToSIMD(Color(css: theme.primaryColor))
        let targetSecondary = colorToSIMD(Color(css: theme.secondaryColor))
        let rate = 1.2
        let blend = 1 - Foundation.exp(-rate * max(0.001, dt))
        overlayPrimary = overlayPrimary + (targetPrimary - overlayPrimary) * Float(blend)
        overlaySecondary = overlaySecondary + (targetSecondary - overlaySecondary) * Float(blend)

        // 上游 overlay 渐变颜色跟随 1s 内阻尼混合后的主题色（useBlendedColors）；混合值必须回写渐变层，
        // 否则 overlayPrimary/Secondary 只存不读、主题色切换不过渡。
        let primarySolid = uiColor(overlayPrimary)
        let secondarySolid = uiColor(overlaySecondary)
        diagonalGradient.colors = [primarySolid.cgColor, primarySolid.withAlphaComponent(0).cgColor,
                                   secondarySolid.withAlphaComponent(0).cgColor, secondarySolid.cgColor]
    }

    private func colorToSIMD(_ color: Color) -> SIMD3<Float> {
        let ui = color.uiColor
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3<Float>(Float(r), Float(g), Float(b))
    }

    private func uiColor(_ simd: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(simd.x), green: CGFloat(simd.y), blue: CGFloat(simd.z), alpha: 1)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        baseColorLayer.frame = bounds
        coverLayer.frame = bounds
        diagonalGradient.frame = bounds
        glowGradient.frame = bounds
        vignetteLayer.frame = bounds
        // 形状 / 粒子按百分比定位：bounds 变化（首次真实布局）后按 spec 重算，避免停在 (0,0)。
        for (spec, drift) in zip(shapeSpecs, driftLayers) {
            drift.position = CGPoint(x: spec.initialX / 100 * bounds.width, y: spec.initialY / 100 * bounds.height)
        }
        for (spec, particle) in zip(particleSpecs, particleLayers) {
            particle.position = CGPoint(x: spec.left / 100 * bounds.width, y: spec.top / 100 * bounds.height)
        }
    }
}
