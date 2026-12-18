import Foundation
import SwiftUI

// MARK: - 时计 Pendolo 调参（对齐上游 pendolo/tuning.ts + types.ts DEFAULT_PENDOLO_TUNING）

/// 上游 showGearDecor：none / subtle / full。
public enum PendoloGearDecor: String, Codable, Sendable {
    case none, subtle, full
}

/// 上游 PendoloTuning（types.ts:630-657）。
public struct PendoloTuning: Equatable, Sendable {
    public var arcRadius: Double
    public var arcAngleDeg: Double
    public var wheelCenterX: Double
    public var wheelCenterY: Double
    public var tickSnappiness: Double
    public var activeScale: Double
    public var showGearDecor: PendoloGearDecor
    public var showCenterGradient: Bool
    public var showCoverOnWatchFace: Bool
    public var enableLineGlow: Bool
    public var mirrorLayout: Bool
    public var tiltDeg: Double
    public var tiltAxisDeg: Double
    public var parallaxDepth: Double
    public var hubView: Bool
    public var hubViewHeight: Double
    public var hubViewBack: Double

    public init(arcRadius: Double = 0.42, arcAngleDeg: Double = 100, wheelCenterX: Double = 0,
                wheelCenterY: Double = 0.5, tickSnappiness: Double = 2.0, activeScale: Double = 1.25,
                showGearDecor: PendoloGearDecor = .subtle, showCenterGradient: Bool = true,
                showCoverOnWatchFace: Bool = false, enableLineGlow: Bool = false, mirrorLayout: Bool = false,
                tiltDeg: Double = 0, tiltAxisDeg: Double = 0, parallaxDepth: Double = 1,
                hubView: Bool = false, hubViewHeight: Double = 1.4, hubViewBack: Double = 1.2) {
        self.arcRadius = arcRadius; self.arcAngleDeg = arcAngleDeg; self.wheelCenterX = wheelCenterX
        self.wheelCenterY = wheelCenterY; self.tickSnappiness = tickSnappiness; self.activeScale = activeScale
        self.showGearDecor = showGearDecor; self.showCenterGradient = showCenterGradient
        self.showCoverOnWatchFace = showCoverOnWatchFace; self.enableLineGlow = enableLineGlow
        self.mirrorLayout = mirrorLayout; self.tiltDeg = tiltDeg; self.tiltAxisDeg = tiltAxisDeg
        self.parallaxDepth = parallaxDepth; self.hubView = hubView; self.hubViewHeight = hubViewHeight
        self.hubViewBack = hubViewBack
    }

    public static let `default` = PendoloTuning()
}

// 上游 dialProjection 区间常量（pendoloDialProjection.ts:9, 67-71）。
public enum PendoloLimits {
    public static let tiltLimitDeg = 70.0
    public static let hubViewHeightMin = 0.4
    public static let hubViewHeightMax = 3.0
    public static let hubViewBackMin = 0.2
    public static let hubViewBackMax = 3.0
}

private enum Keys {
    static let arcRadius = "arcRadius"
    static let arcAngleDeg = "arcAngleDeg"
    static let wheelCenterX = "wheelCenterX"
    static let wheelCenterY = "wheelCenterY"
    static let tickSnappiness = "tickSnappiness"
    static let activeScale = "activeScale"
    static let showGearDecor = "showGearDecor"
    static let showCenterGradient = "showCenterGradient"
    static let showCoverOnWatchFace = "showCoverOnWatchFace"
    static let enableLineGlow = "enableLineGlow"
    static let mirrorLayout = "mirrorLayout"
    static let tiltDeg = "tiltDeg"
    static let tiltAxisDeg = "tiltAxisDeg"
    static let parallaxDepth = "parallaxDepth"
    static let hubView = "hubView"
    static let hubViewHeight = "hubViewHeight"
    static let hubViewBack = "hubViewBack"
}

public enum PendoloTuningResolver {
    /// 上游 numberWithin（tuning.ts:18-23 等）：非有限回退 base，钳进 [lo, hi]。
    private static func numberWithin(_ value: Double?, _ base: Double, _ lo: Double, _ hi: Double) -> Double {
        guard let value, value.isFinite else { return base }
        return min(hi, max(lo, value))
    }

    /// 上游 resolve（tuning.ts:15-57）：缺省取默认，数字钳进区间，装饰枚举校验。
    public static func resolve(_ tuning: [String: JSONValue]?) -> PendoloTuning {
        let base = PendoloTuning.default
        let gearRaw = tuning?[Keys.showGearDecor]?.stringValue
        let gear: PendoloGearDecor
        if let gearRaw, let resolved = PendoloGearDecor(rawValue: gearRaw) {
            gear = resolved
        } else {
            gear = base.showGearDecor
        }

        return PendoloTuning(
            arcRadius: numberWithin(tuning?[Keys.arcRadius]?.doubleValue, base.arcRadius, 0.25, 0.80),
            arcAngleDeg: numberWithin(tuning?[Keys.arcAngleDeg]?.doubleValue, base.arcAngleDeg, 40, 160),
            wheelCenterX: numberWithin(tuning?[Keys.wheelCenterX]?.doubleValue, base.wheelCenterX, -0.30, 0.50),
            wheelCenterY: numberWithin(tuning?[Keys.wheelCenterY]?.doubleValue, base.wheelCenterY, 0.20, 0.80),
            tickSnappiness: numberWithin(tuning?[Keys.tickSnappiness]?.doubleValue, base.tickSnappiness, 0.5, 2.0),
            activeScale: numberWithin(tuning?[Keys.activeScale]?.doubleValue, base.activeScale, 1.00, 1.60),
            showGearDecor: gear,
            showCenterGradient: tuning?[Keys.showCenterGradient]?.boolValue ?? base.showCenterGradient,
            showCoverOnWatchFace: tuning?[Keys.showCoverOnWatchFace]?.boolValue ?? base.showCoverOnWatchFace,
            enableLineGlow: tuning?[Keys.enableLineGlow]?.boolValue ?? base.enableLineGlow,
            mirrorLayout: tuning?[Keys.mirrorLayout]?.boolValue ?? base.mirrorLayout,
            tiltDeg: numberWithin(tuning?[Keys.tiltDeg]?.doubleValue, base.tiltDeg, -PendoloLimits.tiltLimitDeg, PendoloLimits.tiltLimitDeg),
            tiltAxisDeg: numberWithin(tuning?[Keys.tiltAxisDeg]?.doubleValue, base.tiltAxisDeg, -90, 90),
            parallaxDepth: numberWithin(tuning?[Keys.parallaxDepth]?.doubleValue, base.parallaxDepth, 0, 2),
            hubView: tuning?[Keys.hubView]?.boolValue ?? base.hubView,
            hubViewHeight: numberWithin(tuning?[Keys.hubViewHeight]?.doubleValue, base.hubViewHeight,
                                        PendoloLimits.hubViewHeightMin, PendoloLimits.hubViewHeightMax),
            hubViewBack: numberWithin(tuning?[Keys.hubViewBack]?.doubleValue, base.hubViewBack,
                                      PendoloLimits.hubViewBackMin, PendoloLimits.hubViewBackMax))
    }

    public static func dictionary(_ tuning: PendoloTuning) -> [String: JSONValue] {
        [
            Keys.arcRadius: .number(tuning.arcRadius),
            Keys.arcAngleDeg: .number(tuning.arcAngleDeg),
            Keys.wheelCenterX: .number(tuning.wheelCenterX),
            Keys.wheelCenterY: .number(tuning.wheelCenterY),
            Keys.tickSnappiness: .number(tuning.tickSnappiness),
            Keys.activeScale: .number(tuning.activeScale),
            Keys.showGearDecor: .string(tuning.showGearDecor.rawValue),
            Keys.showCenterGradient: .bool(tuning.showCenterGradient),
            Keys.showCoverOnWatchFace: .bool(tuning.showCoverOnWatchFace),
            Keys.enableLineGlow: .bool(tuning.enableLineGlow),
            Keys.mirrorLayout: .bool(tuning.mirrorLayout),
            Keys.tiltDeg: .number(tuning.tiltDeg),
            Keys.tiltAxisDeg: .number(tuning.tiltAxisDeg),
            Keys.parallaxDepth: .number(tuning.parallaxDepth),
            Keys.hubView: .bool(tuning.hubView),
            Keys.hubViewHeight: .number(tuning.hubViewHeight),
            Keys.hubViewBack: .number(tuning.hubViewBack),
        ]
    }
}
