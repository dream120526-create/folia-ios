import Foundation
import SwiftUI
import UIKit
import QuartzCore
import Combine

// MARK: - 时计 Pendolo 舞台视图（对齐上游 PendoloClockworkCanvas.tsx + VisualizerPendolo.tsx）

@MainActor
public final class PendoloStageView: UIView {
    private weak var provider: VisualizerInputProviding?
    private var motion = PendoloClockworkMotionState()
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var beatCancellable: AnyCancellable?

    // 累计自上一帧的节拍（上游 beat list 计数；iOS 由 Core BeatEvent 等效喂入）。
    private var pendingBeats = 0
    private var pendingDownbeats = 0
    private var pendingBeatGain = 1.0
    private var pendingDownbeatGain = 1.0

    private var dialLayer: CAShapeLayer?
    private var gearLayers: [String: CAShapeLayer] = [:]
    private var tickLayers: [CAShapeLayer] = []
    private var lyricLabels: [Int: UILabel] = [:]
    private var lastLineSignature = ""

    // 封面压表盘图层（上游 pendoloClockworkDraw2d.ts:213-232）+ 摆轮主题图标（VisualizerPendolo.tsx:510-516）。
    private var coverLayer: CALayer?
    private var coverMask: CAShapeLayer?
    private var balanceGearLayer: CAShapeLayer?
    private var balanceIconLayer: CAShapeLayer?
    private let coverLoader = StageCoverImageLoader.shared

    public init(inputProvider: VisualizerInputProviding) {
        self.provider = inputProvider
        super.init(frame: .zero)
        backgroundColor = .clear
        setupDial()
        startDisplayLink()
        subscribeBeats()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func subscribeBeats() {
        guard let analysis = AppEnvironment.shared.analysis else { return }
        beatCancellable = analysis.beatPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                guard let self else { return }
                if event.isDownbeat {
                    self.pendingDownbeats += 1
                    self.pendingDownbeatGain = max(self.pendingDownbeatGain, event.strength)
                } else {
                    self.pendingBeats += 1
                    self.pendingBeatGain = max(self.pendingBeatGain, event.strength)
                }
            }
    }

    private func setupDial() {
        let dial = CAShapeLayer()
        dial.fillColor = UIColor(white: 0.08, alpha: 1).cgColor
        dial.strokeColor = UIColor(white: 0.3, alpha: 1).cgColor
        dial.lineWidth = 1
        layer.addSublayer(dial)
        dialLayer = dial

        let cover = CALayer()
        cover.contentsGravity = .resizeAspectFill
        cover.masksToBounds = true
        let mask = CAShapeLayer()
        cover.mask = mask
        layer.addSublayer(cover)
        coverLayer = cover
        coverMask = mask

        let balanceGear = CAShapeLayer()
        balanceGear.fillColor = UIColor(white: 0.16, alpha: 1).cgColor
        balanceGear.strokeColor = UIColor(white: 0.45, alpha: 1).cgColor
        balanceGear.lineWidth = 1
        layer.addSublayer(balanceGear)
        balanceGearLayer = balanceGear

        let balanceIcon = CAShapeLayer()
        balanceIcon.fillColor = UIColor.clear.cgColor
        balanceIcon.lineWidth = 1
        balanceIcon.lineCap = .round
        layer.addSublayer(balanceIcon)
        balanceIconLayer = balanceIcon
    }

    deinit { displayLink?.invalidate() }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutDial()
    }

    private func layoutDial() {
        guard let dialLayer else { return }
        let radius = min(bounds.width, bounds.height) * 0.36
        let center = dialCenter()
        dialLayer.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        dialLayer.path = UIBezierPath(ovalIn: dialLayer.bounds).cgPath
        rebuildTicks(radius: radius, center: center)
    }

    private func dialCenter() -> CGPoint {
        let tuning = currentTuning()
        let x = tuning.mirrorLayout
            ? bounds.width * (1 - tuning.wheelCenterX)
            : bounds.width * tuning.wheelCenterX
        let y = bounds.height * tuning.wheelCenterY
        return CGPoint(x: x, y: y)
    }

    private func currentTuning() -> PendoloTuning {
        PendoloTuningResolver.resolve(
            AppEnvironment.shared.tunings.tuning(for: .pendolo, defaults: PendoloTuningResolver.dictionary(.default)))
    }

    private func rebuildTicks(radius: Double, center: CGPoint) {
        tickLayers.forEach { $0.removeFromSuperlayer() }
        tickLayers.removeAll()
        let tickCount = 60
        for i in 0..<tickCount {
            let angle = Double(i) * 2 * Double.pi / Double(tickCount) - Double.pi / 2
            let inner = radius - (i % 5 == 0 ? 10 : 5)
            let outer = radius - 2
            let path = UIBezierPath()
            path.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
            path.addLine(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
            let tick = CAShapeLayer()
            tick.path = path.cgPath
            tick.strokeColor = UIColor(white: 0.55, alpha: i % 5 == 0 ? 0.9 : 0.5).cgColor
            tick.lineWidth = i % 5 == 0 ? 1.6 : 0.8
            layer.addSublayer(tick)
            tickLayers.append(tick)
        }
    }

    @objc private func handleFrame(_ link: CADisplayLink) {
        guard let provider else { return }
        let input = provider.currentInput
        let tuning = currentTuning()
        let profile = resolvePendoloMotionProfile(input.theme.animationIntensity)

        let now = CACurrentMediaTime()
        let dt = lastTimestamp.map { min(0.05, now - $0) } ?? 0.016
        lastTimestamp = now

        let beat = PendoloClockworkBeatInput(
            beats: pendingBeats, downbeats: pendingDownbeats,
            beatGain: pendingBeatGain, downbeatGain: pendingDownbeatGain)
        let result = stepPendoloClockworkMotion(
            state: &motion, dt: dt, rawBass: input.audioBands.bass,
            paused: input.paused, profile: profile, beat: pendingBeats + pendingDownbeats > 0 ? beat : nil)
        pendingBeats = 0; pendingDownbeats = 0; pendingBeatGain = 1; pendingDownbeatGain = 1

        rebuildGears(tuning: tuning, result: result, profile: profile)
        layoutLyrics(input: input, tuning: tuning, result: result, profile: profile)
        updateCoverAndBalance(input: input, tuning: tuning)
    }

    /// 封面压表盘：圆内裁切（半径 baseRadius*0.88），alpha 0.42 ×（full 1.0 / 其余 0.6）；
    /// 镜像时封面翻回；摆轮图标取 theme.lyricsIcons[0]，未命中回退 Star。
    private func updateCoverAndBalance(input: VisualizerInput, tuning: PendoloTuning) {
        let center = dialCenter()
        let baseRadius = min(bounds.width, bounds.height) * tuning.arcRadius
        let coverRadius = baseRadius * 0.88

        coverLoader.load(input.coverUrl)
        coverLayer?.frame = CGRect(x: center.x - coverRadius, y: center.y - coverRadius,
                                   width: coverRadius * 2, height: coverRadius * 2)
        coverLayer?.contents = coverLoader.image?.cgImage
        coverMask?.frame = coverLayer?.bounds ?? .zero
        coverMask?.path = UIBezierPath(ovalIn: coverMask?.bounds ?? .zero).cgPath
        let fullDecor = tuning.showGearDecor == .full
        coverLayer?.opacity = tuning.showCoverOnWatchFace ? Float(0.42 * (fullDecor ? 1.0 : 0.6)) : 0
        coverLayer?.setAffineTransform(tuning.mirrorLayout
            ? CGAffineTransform(scaleX: -1, y: 1) : .identity)

        let side = tuning.mirrorLayout ? -1 : 1
        let bx = center.x + side * baseRadius * 0.2
        let by = center.y - baseRadius * 0.75
        let br = baseRadius * 0.28
        balanceGearLayer?.isHidden = tuning.showGearDecor == .none
        balanceGearLayer?.frame = CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2)
        balanceGearLayer?.path = gearPath(radius: br, teeth: 24)

        let iconName = input.theme.lyricsIcons?.first
        let icon = StageLucideResolver.resolve(name: iconName)
        let iconSide = br * 1.2
        if let balanceIconLayer {
            balanceIconLayer.isHidden = tuning.showGearDecor == .none
            balanceIconLayer.frame = CGRect(x: bx - iconSide / 2, y: by - iconSide / 2,
                                             width: iconSide, height: iconSide)
            balanceIconLayer.path = StageLucideResolver.cgPath(icon, in: balanceIconLayer.bounds)
            balanceIconLayer.strokeColor = Color(css: input.theme.primaryColor).uiColor.cgColor
        }
    }

    private func rebuildGears(tuning: PendoloTuning, result: PendoloClockworkMotionStepResult,
                              profile: PendoloMotionProfile) {
        let center = dialCenter()
        let baseRadius = min(bounds.width, bounds.height) * tuning.arcRadius

        let decor = tuning.showGearDecor
        let wanted: [String] = decor == .none ? []
            : decor == .subtle ? ["main-sun", "second-spin"]
            : ["main-sun", "second-spin", "trans-spin", "idler", "planet-"]

        for key in gearLayers.keys where !wanted.contains(key) {
            gearLayers[key]?.removeFromSuperlayer()
            gearLayers.removeValue(forKey: key)
        }

        let specs: [(key: String, radius: Double, angle: Double)] = [
            ("main-sun", baseRadius * 0.34, result.phase),
            ("second-spin", baseRadius * 0.22, result.secondGearAngle),
            ("trans-spin", baseRadius * 0.18, result.phase + result.transBeatAngle),
            ("idler", baseRadius * 0.14, -result.phase),
            ("planet-", baseRadius * 0.1, result.phase * 1.3),
        ]
        for spec in specs where wanted.contains(spec.key) {
            let layer: CAShapeLayer
            if let existing = gearLayers[spec.key] {
                layer = existing
            } else {
                layer = CAShapeLayer()
                layer.fillColor = UIColor(white: 0.16, alpha: 1).cgColor
                layer.strokeColor = UIColor(white: 0.45, alpha: 1).cgColor
                layer.lineWidth = 1
                layer.frame = CGRect(x: center.x - spec.radius, y: center.y - spec.radius,
                                     width: spec.radius * 2, height: spec.radius * 2)
                layer.path = gearPath(radius: spec.radius, teeth: spec.key == "second-spin" ? 15 : 24)
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.addSublayer(spokesLayer(radius: spec.radius))
                layer.addSublayer(jewelLayer(radius: spec.radius * 0.16))
                gearLayers[spec.key] = layer
            }
            layer.setAffineTransform(CGAffineTransform(rotationAngle: spec.angle))
        }
    }

    private func gearPath(radius: Double, teeth: Int) -> CGPath {
        let path = UIBezierPath()
        let inner = radius * 0.82
        for i in 0..<teeth * 2 {
            let angle = Double(i) * Double.pi / Double(teeth)
            let r = i % 2 == 0 ? radius : inner
            let point = CGPoint(x: radius + cos(angle) * r, y: radius + sin(angle) * r)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closePath()
        return path.cgPath
    }

    private func spokesLayer(radius: Double) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        let path = UIBezierPath()
        for i in 0..<6 {
            let angle = Double(i) * Double.pi / 3
            path.move(to: CGPoint(x: radius, y: radius))
            path.addLine(to: CGPoint(x: radius + cos(angle) * radius * 0.8, y: radius + sin(angle) * radius * 0.8))
        }
        layer.path = path.cgPath
        layer.strokeColor = UIColor(white: 0.4, alpha: 1).cgColor
        layer.lineWidth = 1.5
        return layer
    }

    private func jewelLayer(radius: Double) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        layer.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)).cgPath
        layer.fillColor = UIColor(white: 0.2, alpha: 1).cgColor
        return layer
    }

    private func layoutLyrics(input: VisualizerInput, tuning: PendoloTuning,
                              result: PendoloClockworkMotionStepResult, profile: PendoloMotionProfile) {
        let center = dialCenter()
        let projection = pendoloProjection(tuning: tuning, center: center)
        let items = calculatePendoloWheelLayout(
            lines: input.lines, targetLineIndex: input.currentLineIndex,
            escapementAngleOffsetRad: result.bassOscillation * 0.12,
            viewportWidth: bounds.width, viewportHeight: bounds.height, tuning: tuning)

        let signature = items.map { "\($0.index):\($0.line.fullText)" }.joined(separator: ",")
        if signature != lastLineSignature {
            rebuildLyricLabels(items: items, input: input, tuning: tuning)
            lastLineSignature = signature
        }

        for item in items {
            guard let label = lyricLabels[item.index] else { continue }
            let projected = projectPendoloDialPoint(projection: projection, x: item.x - center.x, y: item.y - center.y)
            let chorus = resolvePendoloChorusPresentation(isChorus: item.line.isChorus,
                                                          isPlaybackActive: !input.paused, profile: profile)
            label.alpha = CGFloat(item.alpha * (chorus.isActive ? chorus.haloScale : 1))
            label.transform = CGAffineTransform(scaleX: CGFloat(item.scale), y: CGFloat(item.scale))
            label.center = CGPoint(x: center.x + projected.x, y: center.y + projected.y)
            applyLyricColor(label: label, item: item, input: input, chorus: chorus, tuning: tuning)
        }
    }

    private func pendoloProjection(tuning: PendoloTuning, center: CGPoint) -> PendoloDialProjection {
        let tilt: PendoloDialProjection
        if tuning.hubView {
            tilt = buildPendoloHubViewProjection(
                cameraHeightPx: tuning.hubViewHeight * min(bounds.width, bounds.height),
                backDistancePx: tuning.hubViewBack * min(bounds.width, bounds.height),
                targetDistancePx: min(bounds.width, bounds.height) * tuning.arcRadius,
                side: tuning.mirrorLayout ? -1 : 1,
                hubX: center.x, hubY: center.y,
                viewportWidth: bounds.width, viewportHeight: bounds.height)
        } else {
            tilt = buildPendoloTiltProjection(
                tiltDeg: tuning.tiltDeg, axisDeg: tuning.tiltAxisDeg,
                viewportWidth: bounds.width, viewportHeight: bounds.height)
        }
        let dial = buildPendoloDialProjection(tilt: tilt, mirror: tuning.mirrorLayout)
        return buildPendoloLayerProjection(projection: dial, heightPx: pendoloLyricLayerHeight * tuning.parallaxDepth)
    }

    private func rebuildLyricLabels(items: [PendoloLineItem], input: VisualizerInput, tuning: PendoloTuning) {
        lyricLabels.values.forEach { $0.removeFromSuperview() }
        lyricLabels.removeAll()
        for item in items {
            let label = UILabel()
            label.text = item.line.fullText
            label.font = UIFont.systemFont(ofSize: 18, weight: .bold)
            label.textAlignment = .center
            label.lineBreakMode = .byClipping
            addSubview(label)
            lyricLabels[item.index] = label
        }
    }

    private func applyLyricColor(label: UILabel, item: PendoloLineItem, input: VisualizerInput,
                                 chorus: PendoloChorusPresentation, tuning: PendoloTuning) {
        let time = input.currentTime
        let active = time >= item.line.startTime && time <= item.line.endTime
        let fallback = active ? Color(css: input.theme.accentColor) : Color(css: input.theme.primaryColor)
        let tokenColors = Dictionary(uniqueKeysWithValues: (input.theme.wordColors ?? [])
            .map { ($0.word, $0.color) })
        let runs = buildPendoloColorRuns(text: item.line.fullText, graphemeStart: 0,
                                         tokenColors: tokenColors, fallbackColor: fallback)
        let attr = NSMutableAttributedString()
        for run in runs {
            let color: Color
            if chorus.isActive {
                let mix = chorus.accentMix
                color = Color(css: run.color).mix(with: Color(css: input.theme.accentColor), amount: mix)
            } else {
                color = Color(css: run.color)
            }
            attr.append(NSAttributedString(string: run.text, attributes: [
                .foregroundColor: color.uiColor,
                .font: UIFont.systemFont(ofSize: 18, weight: .bold),
            ]))
        }
        label.attributedText = attr
        if tuning.enableLineGlow {
            label.layer.shadowColor = Color(css: input.theme.accentColor).uiColor.cgColor
            label.layer.shadowRadius = 8
            label.layer.shadowOpacity = Float(chorus.glowMultiplier)
        } else {
            label.layer.shadowOpacity = 0
        }
    }
}

private extension Color {
    func mix(with other: Color, amount: Double) -> Color {
        let a = self.uiColor, b = other.uiColor
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return Color(.sRGB,
                     red: ar + (br - ar) * amount,
                     green: ag + (bg - ag) * amount,
                     blue: ab + (bb - ab) * amount,
                     opacity: aa + (ba - aa) * amount)
    }
}
