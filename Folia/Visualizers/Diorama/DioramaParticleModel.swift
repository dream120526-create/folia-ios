import Foundation
import simd
import SwiftUI

// MARK: - 镜台粒子模型（编队点云 + 微尘滑窗 + 节拍涟漪 + 生命周期透明度）
// 位置 / 包络 / 透明度参数对照上游 dioramaSceneConstants.ts、dioramaMoteField.ts、dioramaBeatRipples.ts。

/// 传给 Metal 点精灵的顶点（与 dioramaShaders.metal 对齐）。
public struct DioramaVertex {
    public var position: SIMD3<Float>
    public var color: SIMD3<Float>
    public var size: Float
    public var alpha: Float
    public init(position: SIMD3<Float>, color: SIMD3<Float>, size: Float, alpha: Float) {
        self.position = position; self.color = color; self.size = size; self.alpha = alpha
    }
}

/// 一条活动涟漪（上游 DioramaBeatRipple + 生命周期）。
private struct DioramaRipple {
    var index: Int
    var strength: Double
    var age: Double
}

@MainActor
public final class DioramaParticleModel {
    private let seed: String
    private var tuning: DioramaTuning
    private var frames: [DioramaFrame] = []
    private var anchorsByLine: [Int: [DioramaClusterAnchor]] = [:]
    private var moteBuffer: [Float] = []
    private var ripples: [DioramaRipple] = []

    private var beatEnv: Double = 0
    private var downbeatEnv: Double = 0
    private var beatCount: Int = 0
    private var downbeatCount: Int = 0

    /// 活动行实测排版宽度（世界单位）。
    public private(set) var lastLineWidthWorld: Double = 0

    // 配色阻尼后的当前色（上游 COLOR_DAMP_RATE = 1.2 每秒指数平滑）。
    private var dampPrimary = SIMD3<Float>(1, 1, 1)
    private var dampAccent = SIMD3<Float>(0.55, 0.49, 0.96)
    private var dampSecondary = SIMD3<Float>(0.63, 0.63, 0.72)

    public init(seed: String, tuning: DioramaTuning) {
        self.seed = seed
        self.tuning = tuning
        allocateMotes()
    }

    public func update(tuning: DioramaTuning) {
        self.tuning = tuning
    }

    private func allocateMotes() {
        let total = dioramaMoteWindowLines * tuning.backgroundParticleCircumference
            * tuning.backgroundParticleRadial
        moteBuffer = [Float](repeating: 0, count: total * 3)
    }

    /// 处理一帧节拍事件（由视图订阅 analysis.beatPublisher 后调用）。
    public func registerBeat(_ event: BeatEvent) {
        if event.isDownbeat { downbeatCount += 1 } else { beatCount += 1 }
        let ripple = resolveDioramaBeatRipple(
            kind: event.isDownbeat ? "downbeat" : "beat",
            strength: event.strength,
            intensity: tuning.audioReactivity)
        ripples.append(DioramaRipple(index: ripple.index, strength: ripple.strength, age: 0))
        if ripples.count > 6 { ripples.removeFirst(ripples.count - 6) }
    }

    /// 每帧推进：包络、编队、微尘、涟漪生命周期。
    public func step(input: VisualizerInput, dt: Double) {
        let targetPower = dioramaClamp01(input.audioPower)
        beatEnv = stepDioramaEnvelope(current: beatEnv, target: targetPower, attack: 6, release: 2, delta: dt)
        downbeatEnv = stepDioramaEnvelope(current: downbeatEnv, target: targetPower, attack: 8, release: 2.5, delta: dt)

        dampColors(input: input, dt: dt)
        rebuildFramesAndAnchors(input: input)
        refreshMotes(input: input)
        for i in ripples.indices { ripples[i].age += dt }
        ripples.removeAll { $0.age > 1.4 }
    }

    private func dampColors(input: VisualizerInput, dt: Double) {
        let primary = colorToSIMD(Color(css: input.theme.primaryColor))
        let accent = colorToSIMD(Color(css: input.theme.accentColor))
        let secondary = colorToSIMD(Color(css: input.theme.secondaryColor))
        let rate = dioramaColorDampRate
        let k = Float(1 - Foundation.exp(-rate * dt))
        dampPrimary = dampPrimary + (primary - dampPrimary) * k
        dampAccent = dampAccent + (accent - dampAccent) * k
        dampSecondary = dampSecondary + (secondary - dampSecondary) * k
    }

    /// 上游 DIORAMA_CLUSTER_COLLISION_LINE_SPAN（dioramaGeometry.ts:13）：簇间冲突检测跨度。
    private let collisionSpan = 2
    /// 上游簇间距清系数（dioramaGeometry.ts:15-16）。
    private let clearanceFactor = 1.18
    private let clearanceFloor = 1.8

    private func rebuildFramesAndAnchors(input: VisualizerInput) {
        let count = input.lines.count
        frames = buildDioramaPath(count: count, seed: seed)
        let active = input.currentLineIndex
        let lo = max(0, active - dioramaLinesBehind)
        let hi = min(count - 1, active + dioramaLinesAhead)
        anchorsByLine.removeAll()
        guard tuning.showParticles, tuning.geometryVisibility.enabled else { return }
        guard count > 0, lo <= hi else { return }

        let visibility = tuning.geometryVisibility
        var accepted: [(position: SIMD3<Float>, radius: Double, line: Int)] = []

        for line in lo...hi {
            let frame = frames[line]
            let placement = getDioramaTextPlacement(lineIndex: line, seed: seed, weaveScale: 1)
            let shot = getDioramaShot(lineIndex: line, lines: input.lines, seed: seed,
                                      subMode: visibility.mode)
            let specs = buildDioramaFormation(lineIndex: line, lines: input.lines, seed: seed,
                                              shot: shot, volumeScale: tuning.particleScale)
            var anchors: [DioramaClusterAnchor] = []
            for (slot, spec) in specs.enumerated() {
                // 家族可见性：box→strands / sphere→blobs / cone→ribbons / torus→rings。
                switch spec.kind {
                case .box: guard visibility.strands else { continue }
                case .sphere: guard visibility.blobs else { continue }
                case .cone: guard visibility.ribbons else { continue }
                case .torus: guard visibility.rings else { continue }
                }
                let localR = Float(spec.r)
                let localU = Float(spec.u)
                let localD = Float(spec.d)
                let offsetR = Float(placement.offsetR)
                let offsetU = Float(placement.offsetU)
                let world = SIMD3<Float>(
                    frame.position.x + frame.right.x * localR + frame.up.x * localU + frame.forward.x * localD
                        + frame.right.x * offsetR + frame.up.x * offsetU,
                    frame.position.y + frame.right.y * localR + frame.up.y * localU + frame.forward.y * localD
                        + frame.right.y * offsetR + frame.up.y * offsetU,
                    frame.position.z + frame.right.z * localR + frame.up.z * localU + frame.forward.z * localD
                        + frame.right.z * offsetR + frame.up.z * offsetU)
                let anchor = DioramaClusterAnchor(
                    key: "\(seed):\(line):\(slot):\(spec.kind.rawValue)",
                    sourceLine: line,
                    particleSeed: dioramaHashSeed(seed) + Double(line) * 131 + Double(slot) * 17,
                    kind: DioramaShapeKind(rawValue: spec.kind.rawValue)!,
                    position: world,
                    scale: spec.scale, stretchY: spec.stretchY,
                    upright: spec.upright ? 1 : 0, colorSlot: spec.colorSlot)

                // 上游簇冲突消解：跨跨度内间距小于清系数半径和即丢弃。
                let radius = dioramaClusterRadius(anchor)
                let overlaps = accepted.contains { other in
                    let dist = simd_distance(other.position, world)
                    return abs(other.line - line) <= collisionSpan
                        && dist < Float(clearanceFloor)
                        && dist < Float((other.radius + radius) * clearanceFactor)
                }
                guard !overlaps else { continue }
                accepted.append((world, radius, line))
                anchors.append(anchor)
            }
            anchorsByLine[line] = anchors
        }

        // 活动行实测排版宽度（世界单位），供读头 / 车队定位使用。
        if active >= 0, active < input.lines.count {
            let units = input.lines[active].words.map(\.text)
            let measured = dioramaMeasureActiveUnits(
                fullText: input.lines[active].fullText, units: units,
                font: dioramaRasterFont(theme: input.theme))
            lastLineWidthWorld = Double(measured.lineWidthPx) * dioramaWorldPerPx()
        }
    }

    private func refreshMotes(input: VisualizerInput) {
        let active = input.currentLineIndex
        let lo = max(0, active - dioramaMoteLinesBehind)
        let hi = min(input.lines.count - 1, active + dioramaMoteLinesAhead)
        guard !frames.isEmpty, lo <= hi else { return }
        for line in lo...hi {
            writeDioramaMoteLine(out: &moteBuffer, frame: frames[line], line: line,
                                 circumference: tuning.backgroundParticleCircumference,
                                 radial: tuning.backgroundParticleRadial, seed: seed)
        }
    }

    /// 生成全部顶点：编队 + 微尘 + 涟漪；透明度按邻行生命周期与雾带。
    public func vertices(input: VisualizerInput) -> [DioramaVertex] {
        var vertices: [DioramaVertex] = []
        let clusterPulse = resolveDioramaBeatClusterPulse(beat: beatEnv, downbeat: downbeatEnv)
        let hop = resolveDioramaLyricHop(beat: beatEnv, downbeat: downbeatEnv)
        let active = input.currentLineIndex

        // 编队点云
        for (line, anchors) in anchorsByLine {
            let offset = line - active
            let neighborOpacity = resolveDioramaNeighborLineOpacity(offset: offset)
            let perCluster = max(24, tuning.particleDensity / max(1, anchors.count))
            for anchor in anchors {
                let points = dioramaFormationPoints(anchor: anchor, count: perCluster)
                let color = colorForSlot(anchor.colorSlot, offset: offset)
                for point in points {
                    var p = point
                    p.y += Float(hop)
                    let scale = Float(clusterPulse * tuning.particleScale)
                    vertices.append(DioramaVertex(
                        position: p, color: color * scale,
                        size: Float(tuning.particleScale * 6),
                        alpha: Float(neighborOpacity)))
                }
            }
        }

        // 背景微尘
        let moteCount = moteBuffer.count / 3
        for i in 0..<moteCount {
            let x = moteBuffer[i * 3], y = moteBuffer[i * 3 + 1], z = moteBuffer[i * 3 + 2]
            vertices.append(DioramaVertex(
                position: [x, y, z], color: dampSecondary,
                size: 3.5, alpha: 0.35))
        }

        // 节拍涟漪（扩展环，按档位选半径尺度）
        for ripple in ripples {
            let progress = dioramaSmoothstep01(min(1, ripple.age / 1.1))
            let baseRadius = ripple.index == 0 ? 3.2 : 2.0
            let radius = Float(baseRadius * progress * ripple.strength)
            let ringSegments = 40
            for s in 0..<ringSegments {
                let theta = 2 * Double.pi * Double(s) / Double(ringSegments)
                let p = SIMD3<Float>(cos(Float(theta)) * radius, sin(Float(theta)) * radius, 0)
                let rippleAlpha = Float((1 - progress) * min(1, ripple.strength))
                vertices.append(DioramaVertex(
                    position: p, color: dampAccent, size: 5,
                    alpha: rippleAlpha))
            }
        }

        // 全局密度上限（上游 DIORAMA_PARTICLE_DENSITY_MAX = 1536，低端 GPU 兜底）。
        let cap = DioramaLimits.particleDensityMax * 2
        if vertices.count > cap {
            vertices = Array(vertices.prefix(cap))
        }
        return vertices
    }

    /// 上游编队配色槽（dioramaGeometry.ts:25）：0 primary / 1 accent / 2 secondary / 3 远雾色。
    private func colorForSlot(_ slot: Int, offset: Int) -> SIMD3<Float> {
        switch slot {
        case 1: return dampAccent
        case 2: return dampSecondary
        case 3: return dampPrimary * 0.55
        default: return offset == 0 ? dampAccent : dampPrimary
        }
    }

    private func colorToSIMD(_ color: Color) -> SIMD3<Float> {
        let ui = color.uiColor
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3<Float>(Float(r), Float(g), Float(b))
    }
}
