import Foundation
import simd

// MARK: - 镜台编队路径 / 镜头选型 / 原始体素规格（对齐上游 diorama/cameraPath.ts）
// 路径帧（turtle 平移 + 朝向）、文本放置、镜头权重选型去重、各镜头编队体素逐对照上游实现。

/// 上游 MAX_YAW / MAX_PITCH（:40-41）：路径朝向的偏航 / 俯仰摆动上限。
public let dioramaMaxYaw = 0.5
public let dioramaMaxPitch = 0.32
/// 上游 DIORAMA_HERO_DISTANCE（:45）：相机退避距离。
public let dioramaHeroDistance = 5.2
/// 上游 DIORAMA_CANVAS_LIFT（:49）：编队锚点的竖向抬升基准。
public let dioramaCanvasLift = 0.5
/// 上游 DIORAMA_SAFE_FRAME（:53）：编队中心相对文本安全框的内缩。
public let dioramaSafeFrame = 0.92
/// 上游 DIORAMA_SWAY / LIFT_AMP / DIST_AMP（:57-59）：横向摇摆 / 竖向起伏 / 前后起伏幅度。
public let dioramaSway = 0.4
public let dioramaLiftAmp = 0.4
public let dioramaDistAmp = 0.5
/// 上游 DIORAMA_FOCUS_SNAP（:63）：聚焦帧附近的朝向收敛档位。
public let dioramaFocusSnap = 24
/// 上游文本放置偏移 / 翻滚 / 偏航（:67-71）。
public let dioramaTextOffsetR = 1.8
public let dioramaTextOffsetU = 1.2
public let dioramaTextRoll = 0.2
public let dioramaTextYaw = 0.16
/// 上游 DIORAMA_LOOK_AHEAD（:75）：相机前瞻行数。
public let dioramaLookAhead = 1.1
/// 上游文本淡入 / 淡出距离（:79-80）。
public let dioramaTextFadeDistance = 2.2
public let dioramaOutgoingFadeDistance = 2.6

// MARK: - 路径帧（turtle：位置 + 右/上/前三轴 + 偏航俯仰翻滚）

/// 上游 buildPath（cameraPath.ts:196-229）：确定性蜿蜒路径；中间帧朝向收敛到飞行方向。
public func buildDioramaPath(count: Int, seed: String) -> [DioramaFrame] {
    guard count > 0 else { return [] }
    var frames: [DioramaFrame] = []
    var position = SIMD3<Float>(0, Float(dioramaCanvasLift), 0)
    var yaw: Float = 0
    var pitch: Float = 0
    var roll: Float = 0
    let base = dioramaHashSeed(seed)
    for index in 0..<count {
        let ahead = dioramaSeededUnit(base + Double(index) * 17.13)
        let side = dioramaSeededUnit(base + Double(index) * 17.13 + 1)
        let targetYaw = Float(side - 0.5) * 2 * Float(dioramaMaxYaw)
        let targetPitch = Float(ahead - 0.5) * 2 * Float(dioramaMaxPitch)
        // 聚焦帧附近的路径更直，避免编队在文本前拧成一团。
        let snap = min(1, Double(index) / Double(dioramaFocusSnap))
        yaw += (targetYaw - yaw) * Float(snap)
        pitch += (targetPitch - pitch) * Float(snap)
        roll = Float(dioramaSeededUnit(base + Double(count + index) * 17.13) - 0.5) * 2 * Float(dioramaTextRoll)

        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let up = SIMD3<Float>(sin(pitch), cos(pitch), 0)
        let forward = SIMD3<Float>(sin(yaw), -sin(pitch), cos(yaw))
        frames.append(DioramaFrame(
            position: position,
            forward: forward, right: right, up: up,
            yaw: yaw, pitch: pitch, roll: roll,
            centerRight: right, centerUp: up))
        position += forward * Float(dioramaStepDistance)
    }
    return frames
}

/// 上游 getFrame（:232-239）：越界钳到首 / 尾帧。
public func getDioramaFrame(frames: [DioramaFrame], index: Int) -> DioramaFrame? {
    guard !frames.isEmpty else { return nil }
    let clamped = max(0, min(frames.count - 1, index))
    return frames[clamped]
}

// MARK: - 文本放置

/// 上游 TextPlacement（:243-246）：沿帧右轴 / 上轴的偏移 + 翻滚 + 偏航。
public struct DioramaTextPlacement: Equatable, Sendable {
    public var offsetR: Double
    public var offsetU: Double
    public var roll: Double
    public var yaw: Double
    public init(offsetR: Double, offsetU: Double, roll: Double, yaw: Double) {
        self.offsetR = offsetR; self.offsetU = offsetU
        self.roll = roll; self.yaw = yaw
    }
}

/// 上游 getDioramaTextPlacement（:250-262）：确定性左右偏移，随 weaveScale 收窄。
public func getDioramaTextPlacement(lineIndex: Int, seed: String, weaveScale: Double) -> DioramaTextPlacement {
    let base = dioramaHashSeed(seed)
    let r = (dioramaSeededUnit(base + Double(lineIndex) * 13.17) - 0.5) * 2 * dioramaTextOffsetR * weaveScale
    let u = (dioramaSeededUnit(base + Double(lineIndex) * 13.17 + 1) - 0.5) * 2 * dioramaTextOffsetU
    let roll = (dioramaSeededUnit(base + Double(lineIndex) * 13.17 + 2) - 0.5) * 2 * dioramaTextRoll
    let yaw = (dioramaSeededUnit(base + Double(lineIndex) * 13.17 + 3) - 0.5) * 2 * dioramaTextYaw
    return DioramaTextPlacement(offsetR: r, offsetU: u, roll: roll, yaw: yaw)
}

// MARK: - 镜头选型

/// 上游 SHOT_KINDS（cameraPath.ts:359-366）：顺序与权重表一致。
public enum DioramaShot: String, Sendable, CaseIterable {
    case pushIn
    case pullBack
    case orbit
    case track
    case crane
    case hold
    case swell
    case spiral
    case pendulum
    case flyby
    case arc
    case float
    case glide
}

/// 上游 CHORUS_PART（:373）：chorus|hook|refrain|drop（忽略大小写）。
private func chorusMatch(_ part: String?) -> Bool {
    guard let part else { return false }
    let low = part.lowercased()
    return low.contains("chorus") || low.contains("hook") || low.contains("refrain") || low.contains("drop")
}

private func noteProfile(_ line: LyricLine?) -> (maxNote: Double, avgNote: Double, count: Int) {
    guard let line else { return (0, 0, 0) }
    var maxNote = 0.0
    var sum = 0.0
    var count = 0
    for word in line.words {
        let duration = word.endTime - word.startTime
        if duration > 0 {
            maxNote = max(maxNote, duration)
            sum += duration
            count += 1
        }
    }
    return (maxNote, count > 0 ? sum / Double(count) : 0, count)
}

/// 上游 computeShotWeights（:400-504）：按行内容（副歌 / 词数 / 长音 / 断奏 / 段落起始）与子模式加权。
private func dioramaShotWeights(lineIndex: Int, lines: [LyricLine], subMode: String) -> [DioramaShot: Double] {
    let line = lineIndex < lines.count ? lines[lineIndex] : nil
    let prev = lineIndex > 0 ? lines[lineIndex - 1] : nil
    let wordCount = line?.words.count ?? 0
    let isChorus = (line?.isChorus ?? false) || chorusMatch(line?.songPart)
    let sectionStart: Bool
    if let line, let prev {
        sectionStart = line.blockIndex != prev.blockIndex || line.songPart != prev.songPart
    } else {
        sectionStart = false
    }
    let profile = noteProfile(line)
    let hasLongNote = profile.maxNote >= 1.3
    let staccato = profile.count >= 4 && profile.avgNote > 0 && profile.avgNote <= 0.34

    var w: [DioramaShot: Double] = [
        .pushIn: 1, .pullBack: 1, .orbit: 1, .track: 1, .crane: 1, .hold: 1, .swell: 0.85,
        .spiral: 0.9, .pendulum: 1, .flyby: 0.9, .arc: 1, .float: 0.9, .glide: 1,
    ]

    if isChorus {
        w[.orbit]! += 2.4; w[.pushIn]! += 1.8; w[.spiral]! += 1.2; w[.crane]! += 0.8
        w[.flyby]! += 0.6; w[.arc]! += 1.0; w[.glide]! += 0.6; w[.hold]! -= 0.6; w[.track]! -= 0.2
    } else {
        w[.track]! += 1.1; w[.crane]! += 0.9; w[.hold]! += 0.9; w[.pendulum]! += 0.8
        w[.float]! += 0.8; w[.glide]! += 0.6; w[.arc]! += 0.4
    }

    if wordCount >= 8 {
        w[.track]! += 1.6; w[.pullBack]! += 1; w[.orbit]! -= 0.4; w[.pushIn]! -= 0.3
    } else if wordCount <= 3 {
        w[.pushIn]! += 1.4; w[.orbit]! += 0.9; w[.hold]! += 0.5; w[.track]! -= 0.8
    }

    if sectionStart {
        w[.pullBack]! += 2.2; w[.crane]! += 1.4; w[.glide]! += 1.0; w[.pushIn]! -= 0.4
    }

    if hasLongNote {
        w[.swell]! += 2.4; w[.spiral]! += 1.0; w[.float]! += 1.2; w[.pendulum]! += 0.6
        w[.orbit]! += 0.8; w[.arc]! += 0.6; w[.hold]! += 0.3; w[.track]! -= 0.5
    }

    if staccato {
        w[.track]! += 1.4; w[.flyby]! += 1.5; w[.pushIn]! += 0.8
        w[.swell]! -= 1.6; w[.hold]! -= 0.8; w[.crane]! -= 0.4
    }

    if subMode == "calm" {
        w[.hold]! += 1.4; w[.float]! += 1.3; w[.swell]! += 0.9; w[.glide]! += 0.8
        w[.arc]! += 0.5; w[.crane]! += 0.4
        w[.orbit]! *= 0.4; w[.spiral]! *= 0.35; w[.flyby]! *= 0.3; w[.pendulum]! *= 0.5; w[.pushIn]! *= 0.7
    } else if subMode == "chaotic" {
        w[.orbit]! += 1.3; w[.spiral]! += 1.3; w[.flyby]! += 1.2; w[.pendulum]! += 1.0; w[.pushIn]! += 0.8
        w[.arc]! += 0.6; w[.crane]! += 0.4
        w[.hold]! *= 0.35; w[.float]! *= 0.55; w[.swell]! *= 0.7
    }

    for shot in DioramaShot.allCases { w[shot] = max(0.05, w[shot]!) }
    return w
}

/// 上游 weightedPickShot（:506-514）。
private func weightedPick(_ weights: [DioramaShot: Double], _ u: Double) -> DioramaShot {
    let total = DioramaShot.allCases.reduce(0.0) { $0 + weights[$1]! }
    var acc = min(1, max(0, u)) * total
    for shot in DioramaShot.allCases {
        acc -= weights[shot]!
        if acc <= 0 { return shot }
    }
    return .hold
}

/// 上游 basePickShot（:516-525）。
private func basePick(lineIndex: Int, lines: [LyricLine], seed: String, subMode: String) -> DioramaShot {
    guard lineIndex >= 0, lineIndex < lines.count else { return .hold }
    let u = dioramaSeededUnit(dioramaHashSeed(seed) + Double(lineIndex) * 101 + 7)
    return weightedPick(dioramaShotWeights(lineIndex: lineIndex, lines: lines, subMode: subMode), u)
}

/// 上游 getDioramaShot（:531-547）：与前两个镜头重复就从剩余池里顺移，O(1)。
public func getDioramaShot(lineIndex: Int, lines: [LyricLine], seed: String, subMode: String) -> DioramaShot {
    let pick = basePick(lineIndex: lineIndex, lines: lines, seed: seed, subMode: subMode)
    let prev1 = lineIndex > 0 ? basePick(lineIndex: lineIndex - 1, lines: lines, seed: seed, subMode: subMode) : nil
    let prev2 = lineIndex > 1 ? basePick(lineIndex: lineIndex - 2, lines: lines, seed: seed, subMode: subMode) : nil
    guard pick == prev1 || pick == prev2 else { return pick }
    let others = DioramaShot.allCases.filter { $0 != pick && $0 != prev1 && $0 != prev2 }
    let pool = others.isEmpty ? DioramaShot.allCases.filter { $0 != pick } : others
    let alt = dioramaSeededUnit(dioramaHashSeed(seed) + Double(lineIndex) * 53 + 19)
    let index = Int(min(1, max(0, alt)) * Double(pool.count)) % pool.count
    return pool[index]
}

// MARK: - 编队体素规格

/// 上游编队家族（dioramaGeometry.ts:28-34）：box / sphere / cone / torus。
public enum DioramaFormationKind: String, Sendable {
    case box, sphere, cone, torus
}

/// 上游 DioramaParticleClusterAnchor 几何字段（dioramaGeometry.ts:18-25）。
public struct DioramaFormationSpec: Equatable, Sendable {
    public var kind: DioramaFormationKind
    /// 局部右 / 上 / 深坐标（相对帧局部系 + 文本放置偏移，模型侧合成世界）。
    public var r: Double
    public var u: Double
    public var d: Double
    public var scale: Double
    public var stretchY: Double
    public var upright: Bool
    public var spinSpeed: Double
    public var colorSlot: Int
    /// 视差层：d > 3.5 为 far，否则 near（上游 layer: 'near' | 'far'）。
    public var layerNear: Bool
    public init(kind: DioramaFormationKind, r: Double, u: Double, d: Double, scale: Double,
                stretchY: Double = 1, upright: Bool, spinSpeed: Double = 0,
                colorSlot: Int = 0, layerNear: Bool = true) {
        self.kind = kind; self.r = r; self.u = u; self.d = d; self.scale = scale
        self.stretchY = stretchY; self.upright = upright; self.spinSpeed = spinSpeed
        self.colorSlot = colorSlot; self.layerNear = layerNear
    }
}

/// 上游局部规格（cameraPath.ts:769-778）。
private struct FSpec {
    var kind: DioramaFormationKind
    var r: Double
    var u: Double
    var d: Double
    var scale: Double
    var stretchY: Double
    var upright: Bool
    var colorSlot: Int
}

/// 上游家族半径（dioramaGeometry.ts:28-34 / cameraPath.ts:781-787）。
private func familyRadius(_ kind: DioramaFormationKind) -> Double {
    switch kind {
    case .box: return 0.5
    case .sphere: return 0.74
    case .cone: return 0.68
    case .torus: return 0.9
    }
}

/// 上游 getSpecClearanceRadius（:780-789）。
private func specClearanceRadius(_ spec: FSpec) -> Double {
    familyRadius(spec.kind) * max(familyRadius(spec.kind), spec.stretchY * 0.55)
}

/// 上游 separateSpecs（:793-824）：六轮推开过近体素，深度兜底 ≥ 1。
private func separateSpecs(_ specs: inout [FSpec]) {
    for _ in 0..<6 {
        for a in specs.indices {
            for b in (a + 1)..<specs.count {
                var A = specs[a]
                var B = specs[b]
                let minDist = (specClearanceRadius(A) + specClearanceRadius(B)) * 1.3
                var dr = B.r - A.r
                var du = B.u - A.u
                var dd = B.d - A.d
                var dist = sqrt(dr * dr + du * du + dd * dd)
                if dist >= minDist { continue }
                if dist < 0.001 {
                    dr = 1; du = 0.5; dd = 0.25
                    dist = sqrt(dr * dr + du * du + dd * dd)
                }
                let push = (minDist - dist) / 2 / dist
                A.r -= dr * push; A.u -= du * push; A.d -= dd * push
                B.r += dr * push; B.u += du * push; B.d += dd * push
                specs[a] = A; specs[b] = B
            }
        }
    }
    for i in specs.indices { specs[i].d = max(specs[i].d, 1) }
}

/// 上游 TEXT_CLEAR_LATERAL / TEXT_CLEAR_VERTICAL（:830-831）。
private let textClearLateral = 5.2
private let textClearVertical = 1.4

/// 上游 enforceTextClearance（:832-843）：文本高度处的体素推出横向安全带。
private func enforceTextClearance(_ specs: inout [FSpec]) {
    for i in specs.indices {
        let radius = specClearanceRadius(specs[i]) * dioramaParticleAudioScaleMax
        if abs(specs[i].u) - radius < textClearVertical && abs(specs[i].r) - radius < textClearLateral {
            let side = specs[i].r == 0 ? (i % 2 == 0 ? 1 : -1) : (specs[i].r > 0 ? 1 : -1)
            specs[i].r = Double(side) * (textClearLateral + radius + 0.35)
        }
    }
}

/// 上游 enforceRailClearance（:846-858）：完整云团轮廓留在相机 / 歌词导轨之外。
private func enforceRailClearance(_ specs: inout [FSpec]) {
    for i in specs.indices {
        let radius = specClearanceRadius(specs[i]) * dioramaParticleAudioScaleMax
        let minimum = 2.8 + radius
        let distance = hypot(specs[i].r, specs[i].u)
        guard distance < minimum else { continue }
        let fallbackAngle = (i % 2 == 0 ? 1 : -1) * Double.pi * 0.16
        let dirR = distance > 0.001 ? specs[i].r / distance : Foundation.cos(fallbackAngle)
        let dirU = distance > 0.001 ? specs[i].u / distance : Foundation.sin(fallbackAngle)
        specs[i].r = dirR * minimum
        specs[i].u = dirU * minimum
    }
}

/// 上游 buildFormation（cameraPath.ts:870-1010）：逐镜头生成原始体素规格。
/// 位置以帧局部坐标给出（右/上/前三轴合成在模型侧完成）。
public func buildDioramaFormation(lineIndex: Int, lines: [LyricLine], seed: String,
                                  shot: DioramaShot, volumeScale: Double) -> [DioramaFormationSpec] {
    let salt = dioramaHashSeed(seed) + Double(lineIndex) * 97
    func rnd(_ k: Double) -> Double { dioramaSeededUnit(salt + k) }
    // 上游 getShotDir（:377-378）：编队与相机用同一套左右手性。
    let dirSeed = dioramaSeededUnit(dioramaHashSeed(seed) + Double(lineIndex) * 7 + 3)
    let dir: Double = dirSeed < 0.5 ? -1 : 1
    let safeVolumeScale = min(1.6, max(0.65, volumeScale))

    var specs: [FSpec] = []
    func add(_ kind: DioramaFormationKind, r: Double, u: Double, d: Double, scale: Double,
             stretchY: Double = 1, colorSlot: Int = 0) {
        specs.append(FSpec(kind: kind, r: r, u: u, d: d, scale: scale * safeVolumeScale,
                           stretchY: stretchY, upright: stretchY > 1.2, colorSlot: colorSlot))
    }
    func addPair(_ kind: DioramaFormationKind, lateral: Double, u: Double, d: Double, scale: Double,
                 stretchY: Double = 1, colorSlot: Int = 0) {
        add(kind, r: -abs(lateral), u: u, d: d, scale: scale, stretchY: stretchY, colorSlot: colorSlot)
        add(kind, r: abs(lateral), u: u, d: d, scale: scale, stretchY: stretchY, colorSlot: colorSlot)
    }

    switch shot {
    case .orbit:
        // 稀疏液珠环 + 一枚环体点缀（:892-900）。
        let count = 6
        let radius = 4.4 + rnd(1) * 0.6
        for j in 0..<count {
            let a = (Double(j) / Double(count)) * Double.pi * 2 + rnd(2) * 0.6
            add(j == 0 ? .torus : .sphere,
                r: Foundation.cos(a) * radius, u: Foundation.sin(a) * radius,
                d: 0.6 + rnd(10 + Double(j)) * 1.4,
                scale: 0.42 + rnd(20 + Double(j)) * 0.32)
        }
    case .pushIn:
        // 两道门柱夹道，外加两根更高的远景立柱（:902-909）。
        let gate = 4.3 + rnd(1) * 0.5
        for (side, idx) in zip([-1, 1], 0..<2) {
            add(.box, r: Double(side) * gate, u: -0.6,
                d: 0.5 + rnd(Double(idx)) * 0.5,
                scale: 0.55 + rnd(2 + Double(idx)) * 0.2,
                stretchY: 2.8 + rnd(6 + Double(idx)) * 0.8)
            add(.box, r: Double(side) * (gate + 1.6), u: 0.6,
                d: 4.5 + rnd(3 + Double(idx)) * 2,
                scale: 0.7 + rnd(4 + Double(idx)) * 0.3, stretchY: 3.4)
        }
    case .track:
        // 两侧后退的柱廊，匀速横移掠过（:911-919）。
        for si in 0..<2 {
            let side = si == 0 ? -1 : 1
            for j in 0..<3 {
                add(.box,
                    r: Double(side) * (4.2 + rnd(Double(si * 5 + j)) * 0.4),
                    u: -0.4 + (rnd(Double(si * 7 + j)) - 0.5) * 0.6,
                    d: 0.5 + Double(j) * 2.4,
                    scale: 0.5 + rnd(Double(si * 3 + j)) * 0.15,
                    stretchY: 2.6 + rnd(Double(si + j)) * 0.6)
            }
        }
    case .crane:
        // 头顶拱梁，始终留在文本上方（:921-929）。
        let count = 5
        let radius = 3.6 + rnd(1) * 0.5
        for j in 0..<count {
            let a = Double.pi * (0.15 + 0.7 * (Double(j) / Double(count - 1)))
            add(.box, r: Foundation.cos(a) * radius,
                u: abs(Foundation.sin(a)) * radius + 1.2,
                d: 0.6 + rnd(30 + Double(j)) * 0.8,
                scale: 0.45 + rnd(40 + Double(j)) * 0.25, stretchY: 1.4)
        }
    case .swell:
        // 镜像上升图腾，左右对称撑开气势（:931-938）。
        let lat = 4.2 + rnd(2) * 0.5
        for j in 0..<2 {
            addPair(.box, lateral: lat, u: -1.5 + Double(j) * 2.1, d: 1 + Double(j) * 1.2,
                    scale: 0.48 - Double(j) * 0.06, stretchY: 1.45, colorSlot: j % 2)
        }
        addPair(.sphere, lateral: lat, u: 2.65, d: 3.4, scale: 0.5, stretchY: 1, colorSlot: 0)
    case .spiral:
        // 珠子螺旋盘绕上升（:940-948）。
        let count = 7
        let radius = 4.3
        for j in 0..<count {
            let frac = Double(j) / Double(count - 1)
            let a = dir * frac * Double.pi * 2.2 + rnd(1) * 0.5
            add(.sphere, r: Foundation.cos(a) * radius, u: -2.2 + frac * 5.2,
                d: 0.5 + frac * 2.2, scale: 0.32 + rnd(20 + Double(j)) * 0.2)
        }
    case .pendulum:
        // 歌词上方一排悬挂横杆，摆锤从下方掠过（:951-956）。
        for j in 0..<4 {
            add(.box, r: -3.9 + Double(j) * 2.6 + (rnd(Double(j)) - 0.5) * 0.5,
                u: 3.0 + rnd(Double(j * 2)) * 1.2,
                d: 0.5 + rnd(Double(j * 3)) * 1.2,
                scale: 0.3 + rnd(Double(j * 4)) * 0.12,
                stretchY: 2.2 + rnd(Double(j * 5)) * 0.8)
        }
    case .flyby:
        // 镜像导轨，留出清晰飞行通道（:958-963）。
        for j in 0..<3 {
            addPair(.box, lateral: 4.25 + rnd(Double(j)) * 0.25,
                    u: -0.45 + Double(j) * 0.45, d: 1 + Double(j) * 2.1,
                    scale: 0.42 + rnd(Double(j * 3)) * 0.1, stretchY: 2.2, colorSlot: j % 2)
        }
    case .pullBack:
        // 平衡的深层展开，替代单侧堆积与过大主团（:965-971）。
        addPair(.sphere, lateral: 5.8 + rnd(9) * 0.5, u: 1.25, d: 6.8 + rnd(11),
                scale: 1.25 + rnd(12) * 0.25, stretchY: 1, colorSlot: 0)
        for j in 0..<2 {
            addPair(j == 0 ? .box : .cone, lateral: 4.4 + Double(j) * 1.15,
                    u: -1.4 + Double(j) * 2.2, d: 2.2 + Double(j) * 2.1,
                    scale: 0.58 + rnd(Double(j * 4)) * 0.18,
                    stretchY: j == 0 ? 1.5 : 1, colorSlot: 1)
        }
    case .arc:
        // 远处浅弯柱廊，宽弧线扫过（:973-981）。
        let count = 5
        let radius = 5.2 + rnd(1) * 0.6
        for j in 0..<count {
            let a = (-0.5 + Double(j) / Double(count - 1)) * 1.5 * dir
            add(j == count / 2 ? .torus : .sphere,
                r: Foundation.sin(a) * radius, u: 0.3 + Foundation.cos(a) * 0.7,
                d: 1.0 + rnd(20 + Double(j)) * 1.6,
                scale: 0.45 + rnd(30 + Double(j)) * 0.32)
        }
    case .float:
        // 三排镜像悬浮珠列，轻盈不堆簇（:983-988）。
        for j in 0..<3 {
            addPair(.sphere, lateral: 4.1 + Double(j) * 0.85,
                    u: -1.2 + Double(j) * 1.35, d: 1.2 + Double(j) * 1.55,
                    scale: 0.42 + rnd(Double(j * 4)) * 0.22, stretchY: 1, colorSlot: j % 2)
        }
    case .glide:
        // 镜像上升 pylons 夹住滑行，不挤成单堵墙（:990-995）。
        for j in 0..<3 {
            addPair(.box, lateral: 4.25 + rnd(Double(j)) * 0.3,
                    u: -1.5 + Double(j) * 1.7, d: 1 + Double(j) * 1.7,
                    scale: 0.46 + rnd(Double(j * 2)) * 0.12, stretchY: 1.85, colorSlot: j % 2)
        }
    case .hold:
        // 一对环 + 近景一对珠，安静有序的画框（:997-1002）。
        addPair(.torus, lateral: 5.6, u: 1.55, d: 7.2 + rnd(1),
                scale: 1.05 + rnd(2) * 0.2, stretchY: 1, colorSlot: 0)
        addPair(.sphere, lateral: 4.45, u: -1.1, d: 2.1 + rnd(4),
                scale: 0.58 + rnd(5) * 0.16, stretchY: 1, colorSlot: 1)
    }

    // 上游消解顺序（:1006-1010）：分离 → 导轨 → 文本 → 导轨 → 文本。
    separateSpecs(&specs)
    enforceRailClearance(&specs)
    enforceTextClearance(&specs)
    enforceRailClearance(&specs)
    enforceTextClearance(&specs)

    return specs.enumerated().map { j, spec in
        DioramaFormationSpec(
            kind: spec.kind, r: spec.r, u: spec.u, d: spec.d, scale: spec.scale,
            stretchY: spec.stretchY, upright: spec.upright,
            spinSpeed: 0.04 + rnd(Double(j) * 13 + 5) * 0.1,
            colorSlot: spec.colorSlot, layerNear: spec.d <= 3.5)
    }
}
