import Foundation

// MARK: - 时计运动画像（对齐上游 pendoloMotionProfile.ts）

public struct PendoloMotionProfile: Equatable, Sendable {
    public var balanceSpeedMultiplier: Double
    public var balanceAmplitudeMultiplier: Double
    public var bassResponseMultiplier: Double
    public var escapementSpringMultiplier: Double
    public var escapementDampingMultiplier: Double
    public var chorusHaloOpacity: Double
    public var chorusHaloScale: Double
    public var chorusGlowMultiplier: Double
    public var chorusTransitionDuration: Double
}

/// 上游 PENDOLO_MOTION_PROFILES（motionProfile.ts:17-51）。
public func resolvePendoloMotionProfile(_ intensity: String) -> PendoloMotionProfile {
    switch intensity {
    case "calm":
        return PendoloMotionProfile(
            balanceSpeedMultiplier: 0.72, balanceAmplitudeMultiplier: 0.58,
            bassResponseMultiplier: 0.62, escapementSpringMultiplier: 0.72,
            escapementDampingMultiplier: 1.2, chorusHaloOpacity: 0.22,
            chorusHaloScale: 1.012, chorusGlowMultiplier: 0.72, chorusTransitionDuration: 0.52)
    case "chaotic":
        return PendoloMotionProfile(
            balanceSpeedMultiplier: 1.3, balanceAmplitudeMultiplier: 1.42,
            bassResponseMultiplier: 1.38, escapementSpringMultiplier: 1.3,
            escapementDampingMultiplier: 0.84, chorusHaloOpacity: 0.5,
            chorusHaloScale: 1.045, chorusGlowMultiplier: 1.42, chorusTransitionDuration: 0.3)
    default:
        return PendoloMotionProfile(
            balanceSpeedMultiplier: 1, balanceAmplitudeMultiplier: 1,
            bassResponseMultiplier: 1, escapementSpringMultiplier: 1,
            escapementDampingMultiplier: 1, chorusHaloOpacity: 0.34,
            chorusHaloScale: 1.026, chorusGlowMultiplier: 1, chorusTransitionDuration: 0.42)
    }
}

public struct PendoloChorusPresentation: Equatable, Sendable {
    public var isActive: Bool
    public var accentMix: Double
    public var haloOpacity: Double
    public var haloScale: Double
    public var glowMultiplier: Double
    public var transitionDuration: Double
}

/// 上游 resolvePendoloChorusPresentation（motionProfile.ts:70-84）：副歌强调只落在当前被唱的行。
public func resolvePendoloChorusPresentation(isChorus: Bool?, isPlaybackActive: Bool,
                                             profile: PendoloMotionProfile) -> PendoloChorusPresentation {
    let isActive = (isChorus ?? false) && isPlaybackActive
    return PendoloChorusPresentation(
        isActive: isActive,
        accentMix: isActive ? 0.58 : 0.32,
        haloOpacity: isActive ? profile.chorusHaloOpacity : 0,
        haloScale: isActive ? profile.chorusHaloScale : 1,
        glowMultiplier: isActive ? profile.chorusGlowMultiplier : 0,
        transitionDuration: profile.chorusTransitionDuration)
}
