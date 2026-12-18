import Foundation

// MARK: - 音频相关 UI 私有设置键
// EQ 持久化走 Core 模型 AudioEqualizerSettings，键 "audio.equalizer"（见 AudioEQ.settingsKey）。

enum AudioSettingsKeys {
    /// 缓存上限（MB，0 = 不限制）
    static let cacheLimitMB = SettingKey<Int>("audio.cacheLimitMB", default: 5120)
}
