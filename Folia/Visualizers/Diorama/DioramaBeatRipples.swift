import Foundation

// MARK: - 镜台节拍涟漪（对齐上游 diorama/dioramaBeatRipples.ts）
// 每个节拍 -> 一条中频涟漪；每个重拍 -> 一条低频涟漪（强度乘重拍）；包络驱动整体呼吸与歌词起跳。

/// 上游涟漪强度（dioramaBeatRipples.ts:31-32）。
public let dioramaBeatRippleStrength = 1.6
public let dioramaDownbeatRippleStrength = 2.2

/// 上游低鼓占比阈值（dioramaBeatRipples.ts:80）。
public let dioramaLowBeatShare = 0.5

/// 上游歌词起跳高度（行高，dioramaBeatRipples.ts:110-112）。
public let dioramaLyricHopBeat = 0.25
public let dioramaLyricHopDownbeat = 0.4
private let dioramaLyricHopMax = 0.8

/// 上游 DioramaBeatCounter（dioramaBeatRipples.ts:34-41）。
public struct DioramaBeatCounter: Equatable, Sendable {
    public var beats: Int
    public var downbeats: Int
    public var synced: Bool
    public init(beats: Int = 0, downbeats: Int = 0, synced: Bool = false) {
        self.beats = beats; self.downbeats = downbeats; self.synced = synced
    }
}

/// 上游 stepDioramaBeatCounter（dioramaBeatRipples.ts:55-66）：相对上次步进的新增节拍。
public func stepDioramaBeatCounter(_ counter: inout DioramaBeatCounter,
                                    firedBeats: Int, firedDownbeats: Int) -> (beat: Bool, downbeat: Bool) {
    let newBeats = counter.synced ? firedBeats - counter.beats : 0
    let newDownbeats = counter.synced ? firedDownbeats - counter.downbeats : 0
    counter.beats = firedBeats
    counter.downbeats = firedDownbeats
    counter.synced = true
    // 时钟把重拍也算作一拍；出涟漪的是重拍那一条。
    return (beat: newBeats - newDownbeats > 0, downbeat: newDownbeats > 0)
}

/// 上游 resolveDioramaBeatClusterPulse（dioramaBeatRipples.ts:74-77）：节拍包络驱动的整体呼吸。
public func resolveDioramaBeatClusterPulse(beat: Double, downbeat: Double) -> Double {
    min(dioramaParticleAudioScaleMax,
        1 + max(0, beat) * 0.2 + max(0, downbeat) * 0.28)
}

/// 涟漪档位：0 低频尺度，1 中频尺度。
public struct DioramaBeatRipple: Equatable, Sendable {
    public var index: Int
    public var strength: Double
}

/// 上游 resolveDioramaBeatRipple（dioramaBeatRipples.ts:92-102）。
/// iOS 侧无上游 beatAccents 低鼓占比，gain 取事件 strength；低鼓判定由 Core BeatEvent 降级为普通节拍。
public func resolveDioramaBeatRipple(kind: String, strength: Double, intensity: Double) -> DioramaBeatRipple {
    let gain = max(0, min(1, strength))
    if kind == "downbeat" {
        return DioramaBeatRipple(index: 0, strength: dioramaDownbeatRippleStrength * intensity * gain)
    }
    return DioramaBeatRipple(index: 1, strength: dioramaBeatRippleStrength * intensity * gain)
}

/// 上游 resolveDioramaLyricHop（dioramaBeatRipples.ts:114-117）：当前被唱的词按包络起跳。
public func resolveDioramaLyricHop(beat: Double, downbeat: Double) -> Double {
    min(dioramaLyricHopMax,
        max(0, beat) * dioramaLyricHopBeat + max(0, downbeat) * dioramaLyricHopDownbeat)
}

/// 上游 stepEnvelope（dioramaSceneConstants.ts:107-108）：快攻慢释包络步进。
public func stepDioramaEnvelope(current: Double, target: Double, attack: Double,
                                 release: Double, delta: Double) -> Double {
    let rate = target > current ? attack : release
    return current + (target - current) * (1 - Foundation.exp(-rate * delta))
}

public func dioramaClamp01(_ value: Double) -> Double { min(1, max(0, value)) }

public func dioramaSmoothstep01(_ t: Double) -> Double { t * t * (3 - 2 * t) }
