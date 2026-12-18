import Foundation

// 共享均衡器/效果链模型，1:1 对照上游：
//   src/utils/audioEqualizer.ts（十段模型/预设/自定义槽/归一化）
//   src/utils/audioEffects.ts（九效果控制表）
//   src/utils/audioPresets.ts（六预设：增益曲线+效果链状态）
// UI 写、播放内核读，统一经 SettingsStore 键 "audio.equalizer" 持久化。

public enum AudioEQ {
    public static let minGainDB: Double = -12
    public static let maxGainDB: Double = 12
    /// 十段中心频率（Hz），顺序即推子顺序。
    public static let bandFrequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let bandLabels: [String] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    public static let settingsKey = "audio.equalizer"

    public enum BandShape: String, Sendable { case lowShelf, peaking, highShelf }
    public static func bandShape(_ index: Int) -> BandShape {
        if index == 0 { return .lowShelf }
        if index == bandFrequencies.count - 1 { return .highShelf }
        return .peaking
    }

    public static func clampGain(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxGainDB, max(minGainDB, value))
    }
    /// 十个增益：缺位/非有限读 0，各自夹到 ±12dB。
    public static func normalizeGains(_ raw: [Double]?) -> [Double] {
        let raw = raw ?? []
        return bandFrequencies.indices.map { i in
            i < raw.count ? clampGain(raw[i]) : 0
        }
    }
}

// MARK: - 效果链（九效果，信号流顺序：音调塑形→染色→空间）

public enum AudioEffectId: String, CaseIterable, Codable, Sendable {
    case highpass, lowpass, drive, crush, wow, noise, width, space, punch
}

public struct AudioEffectControl: Sendable {
    public let id: AudioEffectId
    public let min: Double
    public let max: Double
    public let step: Double
    public let neutral: Double
    public let isLog: Bool
    public let unit: String   // "hz" | "ratio"
    public let addsNoise: Bool
}

public enum AudioEffects {
    public static let controls: [AudioEffectControl] = [
        .init(id: .highpass, min: 20, max: 2000, step: 1, neutral: 20, isLog: true, unit: "hz", addsNoise: false),
        .init(id: .lowpass, min: 500, max: 20000, step: 1, neutral: 20000, isLog: true, unit: "hz", addsNoise: false),
        .init(id: .drive, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: false),
        .init(id: .crush, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: true),
        .init(id: .wow, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: false),
        .init(id: .noise, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: true),
        .init(id: .width, min: 0, max: 2, step: 0.01, neutral: 1, isLog: false, unit: "ratio", addsNoise: false),
        .init(id: .space, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: false),
        .init(id: .punch, min: 0, max: 1, step: 0.01, neutral: 0, isLog: false, unit: "ratio", addsNoise: false),
    ]
    public static func control(_ id: AudioEffectId) -> AudioEffectControl {
        controls.first { $0.id == id }!
    }
    public static func clamp(_ id: AudioEffectId, _ value: Double) -> Double {
        let c = control(id)
        guard value.isFinite else { return c.neutral }
        return min(c.max, max(c.min, value))
    }
}

/// 九效果当前值（Codable；缺键归一化为 neutral）。
public struct AudioEffectSettings: Codable, Equatable, Sendable {
    public var highpass: Double = 20
    public var lowpass: Double = 20000
    public var drive: Double = 0
    public var crush: Double = 0
    public var wow: Double = 0
    public var noise: Double = 0
    public var width: Double = 1
    public var space: Double = 0
    public var punch: Double = 0

    public static let neutral = AudioEffectSettings()

    public func value(_ id: AudioEffectId) -> Double {
        switch id {
        case .highpass: return highpass
        case .lowpass: return lowpass
        case .drive: return drive
        case .crush: return crush
        case .wow: return wow
        case .noise: return noise
        case .width: return width
        case .space: return space
        case .punch: return punch
        }
    }
    public mutating func set(_ id: AudioEffectId, _ v: Double) {
        let v = AudioEffects.clamp(id, v)
        switch id {
        case .highpass: highpass = v
        case .lowpass: lowpass = v
        case .drive: drive = v
        case .crush: crush = v
        case .wow: wow = v
        case .noise: noise = v
        case .width: width = v
        case .space: space = v
        case .punch: punch = v
        }
    }
    public var isNeutral: Bool { self == .neutral }

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        for id in AudioEffectId.allCases {
            if let v = try c.decodeIfPresent(Double.self, forKey: CodingKeys(stringValue: id.rawValue)!) {
                set(id, v)
            }
        }
    }
}

// MARK: - 预设（六）与自定义槽（二）

public enum AudioSoundPresetId: String, CaseIterable, Codable, Sendable {
    case flat, lofi, radio, hall, vocal, bass
}

public struct AudioSoundPreset: Sendable {
    public let gains: [Double]
    public let effects: AudioEffectSettings
}

public enum AudioPresets {
    public static let all: [AudioSoundPresetId: AudioSoundPreset] = [
        .flat: .init(gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], effects: .neutral),
        .lofi: .init(gains: [-4, -2, 0, 2, 3, 2, 0, -3, -7, -10], effects: {
            var e = AudioEffectSettings.neutral
            e.highpass = 90; e.lowpass = 6000; e.drive = 0.28; e.crush = 0.45; e.wow = 0.32; e.noise = 0.22; e.width = 0.7; e.space = 0.16; e.punch = 0.4
            return e
        }()),
        .radio: .init(gains: [-12, -8, -3, 2, 4, 4, 2, -3, -8, -12], effects: {
            var e = AudioEffectSettings.neutral
            e.highpass = 420; e.lowpass = 3800; e.drive = 0.42; e.crush = 0.3; e.wow = 0.1; e.noise = 0.2; e.width = 0.12; e.punch = 0.6
            return e
        }()),
        .hall: .init(gains: [1, 1, 0, 0, 0, 0, 1, 1, 1, 0], effects: {
            var e = AudioEffectSettings.neutral
            e.lowpass = 16000; e.width = 1.3; e.space = 0.55; e.punch = 0.15
            return e
        }()),
        .vocal: .init(gains: [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1], effects: {
            var e = AudioEffectSettings.neutral
            e.highpass = 110; e.width = 0.9; e.space = 0.08; e.punch = 0.35
            return e
        }()),
        .bass: .init(gains: [6, 5, 3, 1, 0, -1, -1, 0, 1, 2], effects: {
            var e = AudioEffectSettings.neutral
            e.drive = 0.1; e.width = 1.15; e.punch = 0.45
            return e
        }()),
    ]
}

public struct AudioEqualizerCustomSlot: Codable, Equatable, Sendable {
    public var gains: [Double]
    public var effects: AudioEffectSettings
    public init(gains: [Double] = AudioPresets.all[.flat]!.gains, effects: AudioEffectSettings = .neutral) {
        self.gains = AudioEQ.normalizeGains(gains)
        self.effects = effects
    }
}

/// 持久化模型（上游 AudioEqualizerSettings）。preset 字段是模式 id：六预设 id 或 custom1/custom2。
public struct AudioEqualizerSettings: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var gains: [Double] = AudioPresets.all[.flat]!.gains
    public var preset: String = AudioSoundPresetId.flat.rawValue
    public var effects: AudioEffectSettings = .neutral
    public var customSlots: [AudioEqualizerCustomSlot] = [.init(), .init()]

    public static let customSlotIDs = ["custom1", "custom2"]
    public static let `default` = AudioEqualizerSettings()

    public init() {}

    public var isCustomSlot: Bool { Self.customSlotIDs.contains(preset) }
    public var customSlotIndex: Int? { Self.customSlotIDs.firstIndex(of: preset) }

    /// 应用模式：预设→写入其增益+效果；自定义槽→读槽。拖动推子改写当前自定义槽（上游语义）。
    public mutating func applyMode(_ mode: String) {
        if let pid = AudioSoundPresetId(rawValue: mode), let p = AudioPresets.all[pid] {
            preset = mode
            gains = p.gains
            effects = p.effects
        } else if let idx = Self.customSlotIDs.firstIndex(of: mode) {
            preset = mode
            gains = customSlots[idx].gains
            effects = customSlots[idx].effects
        }
    }
    /// 当前处于自定义槽时，把现增益/效果写回槽。
    public mutating func writeBackCustomSlot() {
        guard let idx = customSlotIndex else { return }
        customSlots[idx] = .init(gains: gains, effects: effects)
    }

    /// 不可信输入归一化（上游 normalizeAudioEqualizerSettings 语义；退役预设 tape/vinyl 迁入自定义槽）。
    public static func normalize(enabled: Bool?, gains: [Double]?, preset: String?, effects: AudioEffectSettings?, customSlots: [AudioEqualizerCustomSlot]?) -> AudioEqualizerSettings {
        var s = AudioEqualizerSettings()
        s.enabled = enabled ?? false
        var slots = customSlots ?? []
        while slots.count < 2 { slots.append(.init()) }
        s.customSlots = Array(slots.prefix(2))
        var mode = preset ?? AudioSoundPresetId.flat.rawValue
        if mode == "tape" || mode == "vinyl" {
            // 退役预设：其持久化增益/效果迁入 custom1（上游 migrate 语义）
            s.customSlots[0] = .init(gains: AudioEQ.normalizeGains(gains), effects: effects ?? .neutral)
            mode = "custom1"
        }
        if AudioSoundPresetId(rawValue: mode) != nil || AudioEqualizerSettings.customSlotIDs.contains(mode) {
            s.preset = mode
        } else {
            s.preset = AudioSoundPresetId.flat.rawValue
        }
        if let idx = s.customSlotIndex {
            s.gains = s.customSlots[idx].gains
            s.effects = s.customSlots[idx].effects
        } else if let pid = AudioSoundPresetId(rawValue: s.preset), let p = AudioPresets.all[pid] {
            // 预设模式下持久化 gains 允许微调（上游自定义槽语义仅自定义槽；预设读曲线）
            s.gains = p.gains
            s.effects = p.effects
        }
        return s
    }
}