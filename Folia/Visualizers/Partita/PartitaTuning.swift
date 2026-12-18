import Foundation
import SwiftUI

// MARK: - 云阶 Partita 调参（对齐上游 partita/tuning.ts + types.ts DEFAULT_PARTITA_TUNING）

/// 上游 `PartitaTuning`：引导线、语义排版、两段错落（0...180）、防重叠。
public struct PartitaTuning: Equatable, Sendable {
    public var showGuideLines: Bool
    public var useSemanticLayout: Bool
    public var staggerMin: Double
    public var staggerMax: Double
    public var avoidOverlap: Bool

    public init(showGuideLines: Bool = true, useSemanticLayout: Bool = true,
                staggerMin: Double = 20, staggerMax: Double = 100, avoidOverlap: Bool = false) {
        self.showGuideLines = showGuideLines
        self.useSemanticLayout = useSemanticLayout
        self.staggerMin = staggerMin
        self.staggerMax = staggerMax
        self.avoidOverlap = avoidOverlap
    }

    /// 上游 DEFAULT_PARTITA_TUNING（types.ts:536-542）。
    public static let `default` = PartitaTuning()
}

private enum PartitaTuningKeys {
    static let showGuideLines = "showGuideLines"
    static let useSemanticLayout = "useSemanticLayout"
    static let staggerMin = "staggerMin"
    static let staggerMax = "staggerMax"
    static let avoidOverlap = "avoidOverlap"
}

public enum PartitaTuningResolver {
    /// 上游 `resolvePartitaTuning`（partitaLayout.ts:83-94）：错落钳到 0...180，两端交换有序。
    public static func resolve(_ tuning: [String: JSONValue]?) -> PartitaTuning {
        let base = PartitaTuning.default
        let rawMin = clampStagger(tuning?[PartitaTuningKeys.staggerMin]?.doubleValue ?? base.staggerMin, fallback: base.staggerMin)
        let rawMax = clampStagger(tuning?[PartitaTuningKeys.staggerMax]?.doubleValue ?? base.staggerMax, fallback: base.staggerMax)
        return PartitaTuning(
            showGuideLines: tuning?[PartitaTuningKeys.showGuideLines]?.boolValue ?? base.showGuideLines,
            useSemanticLayout: tuning?[PartitaTuningKeys.useSemanticLayout]?.boolValue ?? base.useSemanticLayout,
            staggerMin: min(rawMin, rawMax),
            staggerMax: max(rawMin, rawMax),
            avoidOverlap: tuning?[PartitaTuningKeys.avoidOverlap]?.boolValue ?? base.avoidOverlap
        )
    }

    /// 上游 `stagger` 钳制（tuning.ts:13）：非有限值回退默认，区间 0...180。
    private static func clampStagger(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(180, max(0, value))
    }

    /// 持久化字典（对齐上游 modKeys：开关 / 0...180 数字）。
    public static func dictionary(_ tuning: PartitaTuning) -> [String: JSONValue] {
        [
            PartitaTuningKeys.showGuideLines: .bool(tuning.showGuideLines),
            PartitaTuningKeys.useSemanticLayout: .bool(tuning.useSemanticLayout),
            PartitaTuningKeys.staggerMin: .number(tuning.staggerMin),
            PartitaTuningKeys.staggerMax: .number(tuning.staggerMax),
            PartitaTuningKeys.avoidOverlap: .bool(tuning.avoidOverlap),
        ]
    }
}
