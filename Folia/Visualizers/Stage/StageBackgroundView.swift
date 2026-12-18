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
            layer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(spec.initialRotation))
                .scaledBy(x: CGFloat(scale), y: CGFloat(scale)))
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
        shapeLayers = []; iconLayers = []; particleLayers = []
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
        let layer = CAShapeLayer()
        layer.frame = rect
        let faceIsStroke = (spec.type == .circle || spec.type == .square) && !spec.filled
        layer.fillColor = faceIsStroke ? UIColor.clear.cgColor : UIColor(css: theme.secondaryColor).cgColor
        layer.strokeColor = faceIsStroke ? UIColor(css: theme.secondaryColor).cgColor : nil
        layer.lineWidth = 1
        layer.opacity = Float(spec.opacity)
        layer.path = shapePath(type: spec.type, rect: rect)
        layer.position = CGPoint(x: spec.initialX / 100 * bounds.width, y: spec.initialY / 100 * bounds.height)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(spec.initialRotation)))
        shapeLayers.append(layer)
        layer.superlayer?.insertSublayer(layer, above: glowGradient)

        if let slot = spec.iconSlot {
            let icons = theme.lyricsIcons ?? []
            let name: String? = icons.isEmpty ? nil : icons[Int(floor(slot * Double(icons.count))) % icons.count]
            let icon = StageLucideResolver.resolve(name: name)
            let iconLayer = CAShapeLayer()
            let iconSide = side * 0.62
            iconLayer.frame = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
            iconLayer.path = StageLucideResolver.cgPath(icon, in: CGRect(x: 0, y: 0, width: iconSide, height: iconSide))
            iconLayer.strokeColor = UIColor(css: theme.secondaryColor).cgColor
            iconLayer.fillColor = UIColor.clear.cgColor
            iconLayer.lineWidth = 1
            iconLayer.lineCap = .round
            iconLayer.position = layer.position
            iconLayers.append(iconLayer)
            layer.superlayer?.insertSublayer(iconLayer, above: layer)
        }
    }

    private func addParticleLayer(_ spec: StageParticleSpec) {
        let layer = CAShapeLayer()
        let size = spec.size
        layer.frame = CGRect(x: 0, y: 0, width: size, height: size)
        layer.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: size, height: size), transform: nil)
        layer.fillColor = UIColor(css: theme.accentColor).cgColor
        layer.opacity = Float(spec.opacity)
        layer.position = CGPoint(x: spec.left / 100 * bounds.width, y: spec.top / 100 * bounds.height)
        particleLayers.append(layer)
        layer.superlayer?.insertSublayer(layer, above: glowGradient)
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
        let primary = colorToSIMD(Color(css: theme.primaryColor))
        let secondary = colorToSIMD(Color(css: theme.secondaryColor))
        let rate = 1.2
        let blend = 1 - Foundation.exp(-rate * max(0.001, dt))
        overlayPrimary = overlayPrimary + (primary - overlayPrimary) * Float(blend)
        overlaySecondary = overlaySecondary + (secondary - overlaySecondary) * Float(blend)
    }

    private func colorToSIMD(_ color: Color) -> SIMD3<Float> {
        let ui = color.uiColor
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3<Float>(Float(r), Float(g), Float(b))
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        baseColorLayer.frame = bounds
        coverLayer.frame = bounds
        diagonalGradient.frame = bounds
        glowGradient.frame = bounds
        vignetteLayer.frame = bounds
    }
}
