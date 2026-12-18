import Foundation
import simd

// MARK: - 镜台背景微尘场（对齐上游 diorama/dioramaMoteField.ts）
// 滑窗内的环形缓冲：读头前进时，掉队的一行被进入前方的一行原地覆盖，字段外的点不参与聚集。

/// 上游 DIORAMA_STEP_DISTANCE（cameraPath.ts:38）。
public let dioramaStepDistance = 8.0

/// 上游 DioramaFrame（cameraPath.ts:30-36）：路径帧位置与三轴 + 朝向角。
public struct DioramaFrame: Equatable, Sendable {
    public var position: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var right: SIMD3<Float>
    public var up: SIMD3<Float>
    public var yaw: Float
    public var pitch: Float
    public var roll: Float
    public var centerRight: SIMD3<Float>
    public var centerUp: SIMD3<Float>
    public init(position: SIMD3<Float>, forward: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>,
                yaw: Float = 0, pitch: Float = 0, roll: Float = 0,
                centerRight: SIMD3<Float>? = nil, centerUp: SIMD3<Float>? = nil) {
        self.position = position; self.forward = forward; self.right = right; self.up = up
        self.yaw = yaw; self.pitch = pitch; self.roll = roll
        self.centerRight = centerRight ?? right
        self.centerUp = centerUp ?? up
    }
    public static let identity = DioramaFrame(
        position: [0, 0, 0], forward: [0, 0, 1], right: [1, 0, 0], up: [0, 1, 0])
}

/// 上游 composeLocal（cameraPath.ts:275-285）：局部右/上/深坐标合成世界坐标。
public func dioramaComposeLocal(frame: DioramaFrame, right r: Double, up u: Double, depth d: Double) -> SIMD3<Float> {
    frame.position + frame.right * Float(r) + frame.up * Float(u) + frame.forward * Float(d)
}

/// 上游 seededUnit（cameraPath.ts:100-103）：确定性 [0,1) 伪随机。
public func dioramaSeededUnit(_ seed: Double) -> Double {
    let x = Foundation.sin(seed * 12.9898) * 43758.5453
    return x - Foundation.floor(x)
}

/// 上游 hashSeed（cameraPath.ts:105-113）。
public func dioramaHashSeed(_ seed: String?) -> Double {
    guard let seed, !seed.isEmpty else { return 1 }
    var hash = 0
    for scalar in seed.unicodeScalars {
        hash = (hash * 31 + Int(scalar.value)) % 100_000
    }
    return hash == 0 ? 1 : Double(hash)
}

/// 上游 radicalInverse（dioramaMoteField.ts:84-94）：低差异序列基数反函数。
private func dioramaRadicalInverse(_ index: Int, _ base: Int) -> Double {
    var result = 0.0
    var fraction = 1.0 / Double(base)
    var i = index
    while i > 0 {
        result += Double(i % base) * fraction
        i /= base
        fraction /= Double(base)
    }
    return result
}

// 上游微尘壳半径（dioramaMoteField.ts:75-77）。
private let moteInnerRadius = 2.4
private let moteRadialSpan = 5.2
private let moteVerticalSquash = 0.64

/// 上游窗口行数（dioramaMoteField.ts:36-38）。
public let dioramaMoteLinesBehind = 2
public let dioramaMoteLinesAhead = 5
public let dioramaMoteWindowLines = dioramaMoteLinesBehind + dioramaMoteLinesAhead + 1

/// 上游 dioramaMoteSlot（:67-69）：一行归属的环形缓冲槽位。
public func dioramaMoteSlot(_ line: Int) -> Int {
    ((line % dioramaMoteWindowLines) + dioramaMoteWindowLines) % dioramaMoteWindowLines
}

/// 上游 writeDioramaMoteLine（:122-164）：把一行微尘写进对应槽位；按 (seed, line) 确定性再生。
public func writeDioramaMoteLine(out: inout [Float], frame: DioramaFrame, line: Int,
                                 circumference: Int, radial: Int, seed: String?) {
    let base = dioramaHashSeed(seed)
    let goldenAngle = Double.pi * (3 - sqrt(5))
    let twoPi = Double.pi * 2
    let phase = dioramaSeededUnit(base + 991) * twoPi
    let total = circumference * radial
    var write = dioramaMoteSlot(line) * total * 3

    for ri in 0..<radial {
        for ci in 0..<circumference {
            let p = ri * circumference + ci
            let s = base + Double(line) * 131 + Double(p) * 17
            let stratum = (Double(ri) + 0.35 + dioramaSeededUnit(s + 4) * 0.3) / Double(radial)
            let radius = moteInnerRadius + sqrt(stratum) * moteRadialSpan
            let angle = phase + Double(line + ri) * goldenAngle
                + (Double(ci) / Double(circumference)) * twoPi
                + (dioramaSeededUnit(s + 3) - 0.5) * (twoPi / Double(circumference))
            let depth = (dioramaRadicalInverse(p + 1, 2)
                + (dioramaSeededUnit(s + 2) - 0.5) / Double(total) - 0.5) * dioramaStepDistance
            let point = dioramaComposeLocal(
                frame: frame,
                right: cos(angle) * radius,
                up: sin(angle) * radius * moteVerticalSquash,
                depth: depth)
            out[write] = point.x
            out[write + 1] = point.y
            out[write + 2] = point.z
            write += 3
        }
    }
}

// MARK: - 编队点云（对齐上游 dioramaGeometry.ts 家族半径 + cameraPath buildFormation 的原始体素）

/// 上游几何家族（dioramaGeometry.ts:21-25）：box / sphere / cone / torus。
public enum DioramaShapeKind: String, Sendable {
    case box, sphere, cone, torus
}

/// 上游家族半径（dioramaGeometry.ts:28-34）。
public func dioramaFamilyRadius(_ kind: DioramaShapeKind) -> Double {
    switch kind {
    case .box: return 0.5
    case .sphere: return 0.74
    case .cone: return 0.68
    case .torus: return 0.9
    }
}

/// 编队锚点（上游 DioramaParticleClusterAnchor）。
public struct DioramaClusterAnchor: Equatable, Sendable {
    public var key: String
    public var sourceLine: Int
    public var particleSeed: Double
    public var kind: DioramaShapeKind
    public var position: SIMD3<Float>
    public var scale: Double
    public var stretchY: Double
    public var upright: Double
    public var colorSlot: Int
    public init(key: String, sourceLine: Int, particleSeed: Double, kind: DioramaShapeKind,
                position: SIMD3<Float>, scale: Double, stretchY: Double,
                upright: Double = 0.6, colorSlot: Int = 0) {
        self.key = key; self.sourceLine = sourceLine; self.particleSeed = particleSeed
        self.kind = kind; self.position = position; self.scale = scale; self.stretchY = stretchY
        self.upright = upright; self.colorSlot = colorSlot
    }
}

/// 上游 getClusterRadius（dioramaGeometry.ts:27-38）。
public func dioramaClusterRadius(_ anchor: DioramaClusterAnchor) -> Double {
    let family = dioramaFamilyRadius(anchor.kind)
    return anchor.scale * max(family, anchor.stretchY * 0.55) * dioramaParticleAudioScaleMax
}

/// 生成一个编队内的点（局部空间）。形状参数对照上游原始体素：方块 / 球 / 锥 / 环。
public func dioramaFormationPoints(anchor: DioramaClusterAnchor, count: Int) -> [SIMD3<Float>] {
    var points: [SIMD3<Float>] = []
    points.reserveCapacity(count)
    for i in 0..<count {
        let s = anchor.particleSeed + Double(i) * 17.13
        let r1 = dioramaSeededUnit(s + 1)
        let r2 = dioramaSeededUnit(s + 2)
        let r3 = dioramaSeededUnit(s + 3)
        let radius = dioramaFamilyRadius(anchor.kind) * anchor.scale
        var local: SIMD3<Float>
        switch anchor.kind {
        case .box:
            local = [Float((r1 - 0.5) * 2 * radius),
                     Float((r2 - 0.5) * 2 * radius * anchor.stretchY),
                     Float((r3 - 0.5) * 2 * radius)]
        case .sphere:
            let theta = 2 * Double.pi * r1
            let phi = Foundation.acos(2 * r2 - 1)
            local = [Float(radius * Foundation.sin(phi) * Foundation.cos(theta)),
                     Float(radius * Foundation.sin(phi) * Foundation.sin(theta) * anchor.stretchY),
                     Float(radius * Foundation.cos(phi))]
        case .cone:
            let t = r3
            let theta = 2 * Double.pi * r1
            local = [Float(radius * t * Foundation.cos(theta)),
                     Float(radius * t * Foundation.sin(theta) * anchor.stretchY),
                     Float(radius * (1 - t) * 2 - radius)]
        case .torus:
            let theta = 2 * Double.pi * r1
            let tube = (r2 - 0.5) * 0.18 * radius
            local = [Float((radius + tube) * Foundation.cos(theta)),
                     Float((radius + tube) * Foundation.sin(theta) * anchor.stretchY),
                     Float(tube)]
        }
        points.append(anchor.position + local)
    }
    return points
}
