import Foundation

// MARK: - 流光 classic 调参（对齐上游 types.ts DEFAULT_CLASSIC_TUNING + tuning.ts 钳制）

public struct ClassicTuning: Equatable, Sendable {
    public var enableWordRotation: Bool
    public var breathingFloatMultiplier: Double
    public var useLegacyLayout: Bool
    public var wordSpacing: Double
    public var avoidOverlap: Bool

    public static let `default` = ClassicTuning(
        enableWordRotation: true,
        breathingFloatMultiplier: 1,
        useLegacyLayout: false,
        wordSpacing: 0.7,
        avoidOverlap: false)

    public init(enableWordRotation: Bool, breathingFloatMultiplier: Double, useLegacyLayout: Bool,
                wordSpacing: Double, avoidOverlap: Bool) {
        self.enableWordRotation = enableWordRotation
        self.breathingFloatMultiplier = breathingFloatMultiplier
        self.useLegacyLayout = useLegacyLayout
        self.wordSpacing = wordSpacing
        self.avoidOverlap = avoidOverlap
    }

    public static func resolve(_ patch: [String: JSONValue]?) -> ClassicTuning {
        let base = Self.default
        guard let patch else { return base }
        return ClassicTuning(
            enableWordRotation: patch["enableWordRotation"]?.boolValue ?? base.enableWordRotation,
            breathingFloatMultiplier: clamp(patch["breathingFloatMultiplier"]?.doubleValue ?? base.breathingFloatMultiplier, 0, 2),
            useLegacyLayout: patch["useLegacyLayout"]?.boolValue ?? base.useLegacyLayout,
            wordSpacing: clamp(patch["wordSpacing"]?.doubleValue ?? base.wordSpacing, 0, 2),
            avoidOverlap: patch["avoidOverlap"]?.boolValue ?? base.avoidOverlap)
    }

    public var asJSON: [String: JSONValue] {
        [
            "enableWordRotation": .bool(enableWordRotation),
            "breathingFloatMultiplier": .number(breathingFloatMultiplier),
            "useLegacyLayout": .bool(useLegacyLayout),
            "wordSpacing": .number(wordSpacing),
            "avoidOverlap": .bool(avoidOverlap),
        ]
    }
}
