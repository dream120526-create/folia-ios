import Foundation
import Combine

// MARK: - 歌曲过渡设置（模块私有键，持久化走 SettingsStore；时长复用旧键 playback.crossfadeSec）

/// 过渡样式（对齐上游 automix / crossfade）。
public enum TransitionMode: String, Codable, CaseIterable, Sendable {
    /// 智能过渡：分析 BPM / 拍点相位 / 首尾调性与能量，在最佳节点对齐过渡。
    case automix
    /// 交叉渐入渐出：按设定时长依次淡入淡出（equal-power）。
    case crossfade
}

/// 过渡设置快照（UI 与引擎共用；不自行持久化，读写均经 SettingsStore 键）。
public struct TransitionPreference: Equatable, Sendable {
    /// 总开关：关 = 不重叠直接切。
    public var enabled: Bool
    /// 过渡样式。
    public var mode: TransitionMode
    /// 交叉渐入渐出时长（秒），合法区间 1...25。
    public var durationSec: Double

    public init(enabled: Bool, mode: TransitionMode, durationSec: Double) {
        self.enabled = enabled
        self.mode = mode
        self.durationSec = durationSec
    }
}

enum TransitionSettingsKeys {
    /// 总开关，默认关。
    static let transitionEnabled = SettingKey<Bool>("playback.transitionEnabled", default: false)
    /// 过渡样式，默认交叉渐入渐出。
    static let transitionMode = SettingKey<TransitionMode>("playback.transitionMode", default: .crossfade)
}
