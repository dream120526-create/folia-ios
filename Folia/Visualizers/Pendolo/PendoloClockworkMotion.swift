import Foundation

// MARK: - 时计擒纵运动（对齐上游 pendoloClockworkMotion.ts）
// 摆轮相位 + 秒轮 / 传动轮弹簧仿真；节拍驱动齿轮对位与摆轮换向。

/// 上游 PendoloClockworkMotionState（clockworkMotion.ts:15-31）。
public struct PendoloClockworkMotionState: Equatable, Sendable {
    public var phase: Double
    public var smoothedBass: Double
    public var secondGearElapsed: Double
    public var secondGearStep: Double
    public var secondGearAngle: Double
    public var secondGearVelocity: Double
    public var balanceDirection: Double
    public var balanceAmplitude: Double
    public var balanceAngle: Double
    public var balanceVelocity: Double
    public var transBeatTarget: Double
    public var transBeatAngle: Double
    public var transBeatVelocity: Double

    public init() {
        phase = 0; smoothedBass = 0.15; secondGearElapsed = 0; secondGearStep = 0
        secondGearAngle = 0; secondGearVelocity = 0; balanceDirection = 1
        balanceAmplitude = 0; balanceAngle = 0; balanceVelocity = 0
        transBeatTarget = 0; transBeatAngle = 0; transBeatVelocity = 0
    }
}

/// 上游 PendoloClockworkBeatInput（:34-39）。
public struct PendoloClockworkBeatInput: Equatable, Sendable {
    public var beats: Int
    public var downbeats: Int
    public var beatGain: Double
    public var downbeatGain: Double
    public init(beats: Int = 0, downbeats: Int = 0, beatGain: Double = 1, downbeatGain: Double = 1) {
        self.beats = beats; self.downbeats = downbeats
        self.beatGain = beatGain; self.downbeatGain = downbeatGain
    }
}

/// 上游 PendoloClockworkMotionStepResult（:41-48）。
public struct PendoloClockworkMotionStepResult: Equatable, Sendable {
    public var bass: Double
    public var bassOscillation: Double
    public var secondGearAngle: Double
    public var transBeatAngle: Double
    public var phase: Double
}

// 上游齿轮齿数与弹簧常数（clockworkMotion.ts:68-81）。
private let transTeeth = 24
private let secondTeeth = 15
private let beatGearStiffness = 260.0
private let beatGearDamping = 19.0
private let swingBase = 0.25
private let swingGain = 0.6
private let swingStiffness = 140.0
private let swingDamping = 9.0

/// 上游 normalizePendoloBass（:84-87）：兼容 0...1 与 0...255 输入。
public func normalizePendoloBass(_ value: Double) -> Double {
    let norm = value > 1 ? value / 255 : value
    return max(0, min(1, norm))
}

/// 上游 stepPendoloClockworkMotion（:93-168）。
public func stepPendoloClockworkMotion(
    state: inout PendoloClockworkMotionState,
    dt: Double,
    rawBass: Double,
    paused: Bool,
    profile: PendoloMotionProfile,
    beat: PendoloClockworkBeatInput?
) -> PendoloClockworkMotionStepResult {
    let clampedBass = normalizePendoloBass(rawBass)
    state.smoothedBass += (clampedBass - state.smoothedBass)
        * min(0.24, 0.12 * profile.bassResponseMultiplier)
    let bass = state.smoothedBass

    if !paused {
        state.phase += dt
            * (2.8 + bass * 3.5 * profile.bassResponseMultiplier)
            * profile.balanceSpeedMultiplier

        if let beat {
            if beat.downbeats > 0 {
                state.transBeatTarget += Double.pi * 2
                state.secondGearStep -= Double(secondTeeth)
            } else if beat.beats > 0 {
                state.transBeatTarget += (Double.pi * 2) / Double(transTeeth)
                state.secondGearStep -= 1
            }
            let secondTarget = state.secondGearStep * (Double.pi * 2 / Double(secondTeeth))
            let damping = Foundation.exp(-beatGearDamping * dt)
            state.secondGearVelocity += (secondTarget - state.secondGearAngle) * beatGearStiffness * dt
            state.secondGearVelocity *= damping
            state.secondGearAngle += state.secondGearVelocity * dt
            state.transBeatVelocity += (state.transBeatTarget - state.transBeatAngle) * beatGearStiffness * dt
            state.transBeatVelocity *= damping
            state.transBeatAngle += state.transBeatVelocity * dt

            if beat.beats > 0 || beat.downbeats > 0 {
                state.balanceDirection = -state.balanceDirection
                let gain = beat.downbeats > 0 ? beat.downbeatGain : beat.beatGain
                state.balanceAmplitude = (swingBase + swingGain * min(1, gain)) * profile.balanceAmplitudeMultiplier
            }
            let target = state.balanceDirection * state.balanceAmplitude
            state.balanceVelocity += (target - state.balanceAngle) * swingStiffness * dt
            state.balanceVelocity *= Foundation.exp(-swingDamping * dt)
            state.balanceAngle += state.balanceVelocity * dt
        } else {
            state.secondGearElapsed += dt
            let completedSteps = Foundation.floor(state.secondGearElapsed)
            if completedSteps > 0 {
                state.secondGearStep += completedSteps
                state.secondGearElapsed -= completedSteps
            }
            let secondGearTarget = state.secondGearStep * (Double.pi * 2 / 15)
            let displacement = secondGearTarget - state.secondGearAngle
            state.secondGearVelocity += displacement * 92 * profile.escapementSpringMultiplier * dt
            state.secondGearVelocity *= Foundation.exp(-13 * profile.escapementDampingMultiplier * dt)
            state.secondGearAngle += state.secondGearVelocity * dt
        }
    }

    let bassOscillation: Double
    if beat != nil {
        bassOscillation = state.balanceAngle
    } else {
        bassOscillation = Foundation.sin(state.phase)
            * (0.15 + bass * 0.70 * profile.bassResponseMultiplier)
            * profile.balanceAmplitudeMultiplier
    }

    return PendoloClockworkMotionStepResult(
        bass: bass,
        bassOscillation: bassOscillation,
        secondGearAngle: state.secondGearAngle,
        transBeatAngle: beat != nil ? state.transBeatAngle : 0,
        phase: state.phase)
}
