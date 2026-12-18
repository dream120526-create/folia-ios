import Foundation

// MARK: - 心象 cadenza 调参（对齐上游 types.ts DEFAULT_CADENZA_TUNING + tuning.ts）

public struct CadenzaTuning: Equatable, Sendable {
    public var fontScale: Double
    public var widthRatio: Double
    public var motionAmount: Double
    public var glowIntensity: Double
    public var beamIntensity: Double

    public static let `default` = CadenzaTuning(
        fontScale: 1.12,
        widthRatio: 0.72,
        motionAmount: 1,
        glowIntensity: 1,
        beamIntensity: 0)

    public init(fontScale: Double, widthRatio: Double, motionAmount: Double,
                glowIntensity: Double, beamIntensity: Double) {
        self.fontScale = fontScale
        self.widthRatio = widthRatio
        self.motionAmount = motionAmount
        self.glowIntensity = glowIntensity
        self.beamIntensity = beamIntensity
    }

    public static func resolve(_ patch: [String: JSONValue]?) -> CadenzaTuning {
        let base = Self.default
        // 上游 tuning.ts read/merge：光束已从样式移除，无论存档/传入值一律强制为 0。
        return CadenzaTuning(
            fontScale: clamp(patch?["fontScale"]?.doubleValue ?? base.fontScale, 0.5, 2),
            widthRatio: clamp(patch?["widthRatio"]?.doubleValue ?? base.widthRatio, 0.3, 1),
            motionAmount: clamp(patch?["motionAmount"]?.doubleValue ?? base.motionAmount, 0, 2),
            glowIntensity: clamp(patch?["glowIntensity"]?.doubleValue ?? base.glowIntensity, 0, 1.6),
            beamIntensity: 0)
    }

    public var asJSON: [String: JSONValue] {
        [
            "fontScale": .number(fontScale),
            "widthRatio": .number(widthRatio),
            "motionAmount": .number(motionAmount),
            "glowIntensity": .number(glowIntensity),
            "beamIntensity": .number(beamIntensity),
        ]
    }
}
