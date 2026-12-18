import Foundation

// MARK: - 播放模块私有设置键（对齐上游 useAudioSettingsStore；UI 设置页按同名键绑定）

enum PlaybackSettingsKeys {
    /// 完整 EQ/效果链模型（Core `AudioEqualizerSettings`，键 "audio.equalizer"）
    static let eqSettings = SettingKey<AudioEqualizerSettings>(AudioEQ.settingsKey, default: .default)
    /// 缓存容量上限（MB；0 = 不限）
    static let cacheLimitMB = SettingKey<Int>("audio.cacheLimitMB", default: 5120)
    /// 无法播放时自动跳过（上游默认关）
    static let autoSkipUnplayable = SettingKey<Bool>("playback.autoSkipUnplayable", default: false)
}
