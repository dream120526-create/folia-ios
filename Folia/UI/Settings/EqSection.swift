import SwiftUI

// MARK: - 均衡器 / 效果链设置
// 对齐上游 src/components/panelTab/equalizer/ 与 src/utils/audioEqualizer.ts、audioEffects.ts：
// 十段推子网格 + 六预设 + 两自定义槽 + 九效果滑杆。
// 持久化走 Core 模型 AudioEqualizerSettings，键 "audio.equalizer"；播放内核消费同一键做 DSP。

public struct EqSection: View {
    @State private var eq: AudioEqualizerSettings = Self.loadInitial()

    private static let equalizerKey = SettingKey<AudioEqualizerSettings>(
        AudioEQ.settingsKey, default: .default)

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle(FoliaStrings.eqEnabled, isOn: Binding(
                get: { eq.enabled },
                set: { enabled in
                    var next = eq
                    next.enabled = enabled
                    persist(next)
                }))

            presetChips

            VStack(alignment: .leading, spacing: 14) {
                bandGrid
                effectGrid
            }
            .opacity(eq.enabled ? 1 : 0.4)
        }
    }

    // MARK: 预设与自定义槽

    private var presetIds: [String] {
        AudioSoundPresetId.allCases.map(\.rawValue) + AudioEqualizerSettings.customSlotIDs
    }

    private var presetChips: some View {
        HStack(alignment: .top, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(presetIds, id: \.self) { mode in
                        chip(mode)
                    }
                }
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                resetActiveSlot()
            } label: {
                Label(FoliaStrings.eqReset, systemImage: "arrow.counterclockwise")
            }
            .disabled(!eq.isCustomSlot)
        }
    }

    private func chip(_ mode: String) -> some View {
        let selected = eq.preset == mode
        return Button {
            applyPreset(mode)
        } label: {
            Text(Self.presetLabel(mode))
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    selected ? Color(css: "#8B7CF6") : Color.white.opacity(0.08),
                    in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: 十段推子

    private var bandGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(FoliaStrings.eqGain).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(AudioEQ.bandFrequencies.indices, id: \.self) { index in
                        BandFader(
                            gain: eq.gains[safe: index] ?? 0,
                            label: AudioEQ.bandLabels[index],
                            onPreview: { updateBand(index, $0) })
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: 九效果滑杆

    private var effectGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(FoliaStrings.eqEffects).font(.headline)
                Spacer()
                Text(FoliaStrings.eqEffectsHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(AudioEffects.controls, id: \.id) { control in
                effectRow(control)
            }
        }
    }

    private func effectRow(_ control: AudioEffectControl) -> some View {
        let value = eq.effects.value(control.id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Self.effectLabel(control.id))
                if control.addsNoise {
                    Text(FoliaStrings.eqNoiseTag)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(css: "#8B7CF6"), in: Capsule())
                        .accessibilityHint(FoliaStrings.eqNoiseTagHint)
                }
                Spacer()
                Text(Self.effectValueText(control, value))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { Self.sliderPosition(control, value) },
                set: { position in
                    let next = Self.effectValue(control, position)
                    if next != value { updateEffect(control.id, next) }
                }),
                   in: 0...1)
            .tint(Color(css: "#8B7CF6"))
        }
    }

    // MARK: 变更写入（上游语义：编辑落当前自定义槽，内置槽位编辑改写 custom1）

    private func applyPreset(_ mode: String) {
        var next = eq
        next.applyMode(mode)
        next.enabled = true
        persist(next)
    }

    private func updateBand(_ index: Int, _ value: Double) {
        var next = eq
        let slotId = next.isCustomSlot ? next.preset : AudioEqualizerSettings.customSlotIDs[0]
        guard let slotIndex = AudioEqualizerSettings.customSlotIDs.firstIndex(of: slotId) else { return }
        next.gains[index] = AudioEQ.clampGain(value)
        next.preset = slotId
        next.enabled = true
        next.customSlots[slotIndex] = AudioEqualizerCustomSlot(gains: next.gains, effects: next.effects)
        persist(next)
    }

    private func updateEffect(_ id: AudioEffectId, _ value: Double) {
        var next = eq
        let slotId = next.isCustomSlot ? next.preset : AudioEqualizerSettings.customSlotIDs[0]
        guard let slotIndex = AudioEqualizerSettings.customSlotIDs.firstIndex(of: slotId) else { return }
        next.effects.set(id, value)
        next.preset = slotId
        next.enabled = true
        next.customSlots[slotIndex] = AudioEqualizerCustomSlot(gains: next.gains, effects: next.effects)
        persist(next)
    }

    private func resetActiveSlot() {
        guard let slotIndex = eq.customSlotIndex else { return }
        var next = eq
        next.gains = AudioPresets.all[.flat]!.gains
        next.effects = .neutral
        next.customSlots[slotIndex] = AudioEqualizerCustomSlot(gains: next.gains, effects: next.effects)
        persist(next)
    }

    private func persist(_ next: AudioEqualizerSettings) {
        eq = next
        SettingsStore.shared.set(Self.equalizerKey, next)
    }

    // MARK: 旧键迁移

    private static func loadInitial() -> AudioEqualizerSettings {
        var s = SettingsStore.shared.value(equalizerKey)
        let legacyKey = "setting.audio.eq.enabled"
        if let data = UserDefaults.standard.data(forKey: legacyKey),
           let enabled = try? JSONDecoder().decode(Bool.self, from: data) {
            s.enabled = enabled
        }
        return s
    }

    // MARK: 文案与刻度换算

    private static func presetLabel(_ id: String) -> String {
        switch id {
        case AudioSoundPresetId.flat.rawValue: return FoliaStrings.presetFlat
        case AudioSoundPresetId.lofi.rawValue: return FoliaStrings.presetLofi
        case AudioSoundPresetId.radio.rawValue: return FoliaStrings.presetRadio
        case AudioSoundPresetId.hall.rawValue: return FoliaStrings.presetHall
        case AudioSoundPresetId.vocal.rawValue: return FoliaStrings.presetVocal
        case AudioSoundPresetId.bass.rawValue: return FoliaStrings.presetBass
        case AudioEqualizerSettings.customSlotIDs[0]: return FoliaStrings.presetCustom1
        case AudioEqualizerSettings.customSlotIDs[1]: return FoliaStrings.presetCustom2
        default: return id
        }
    }

    private static func effectLabel(_ id: AudioEffectId) -> String {
        switch id {
        case .highpass: return FoliaStrings.effectHighpass
        case .lowpass: return FoliaStrings.effectLowpass
        case .drive: return FoliaStrings.effectDrive
        case .crush: return FoliaStrings.effectCrush
        case .wow: return FoliaStrings.effectWow
        case .noise: return FoliaStrings.effectNoise
        case .width: return FoliaStrings.effectWidth
        case .space: return FoliaStrings.effectSpace
        case .punch: return FoliaStrings.effectPunch
        }
    }

    /// 0…1 滑杆位置 → 效果值（对数截止按对数映射，线性按步进网格；对齐上游 audioEffects.ts）。
    private static func effectValue(_ control: AudioEffectControl, _ position: Double) -> Double {
        let ratio = min(1, max(0, position))
        if control.isLog {
            let min = log(control.min)
            let span = log(control.max) - min
            return round(exp(min + ratio * span))
        }
        let raw = control.min + ratio * (control.max - control.min)
        return round(raw / control.step) * control.step
    }

    /// 效果值 → 0…1 滑杆位置。
    private static func sliderPosition(_ control: AudioEffectControl, _ value: Double) -> Double {
        let clamped = AudioEffects.clamp(control.id, value)
        if control.isLog {
            let min = log(control.min)
            let span = log(control.max) - min
            return (log(clamped) - min) / span
        }
        return (clamped - control.min) / (control.max - control.min)
    }

    private static func effectValueText(_ control: AudioEffectControl, _ value: Double) -> String {
        if control.unit == "hz" {
            return value >= 1000 ? String(format: "%.1f kHz", value / 1000) : "\(Int(round(value))) Hz"
        }
        return "\(Int(round(value * 100)))%"
    }
}

// MARK: - 单段推子（垂直拖动）

private struct BandFader: View {
    let gain: Double
    let label: String
    let onPreview: (Double) -> Void

    private let minGain = AudioEQ.minGainDB
    private let maxGain = AudioEQ.maxGainDB

    var body: some View {
        VStack(spacing: 6) {
            Text(Self.signed(gain))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                let travel = max(geo.size.height - 16, 1)
                let ratio = (gain - minGain) / (maxGain - minGain)
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 6)
                    Circle()
                        .fill(.white)
                        .frame(width: 16, height: 16)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .offset(y: -ratio * travel)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let fromTop = min(1, max(0, (value.location.y - 8) / travel))
                    onPreview(maxGain - fromTop * (maxGain - minGain))
                })
            }
            .frame(width: 24, height: 150)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private static func signed(_ gain: Double) -> String {
        let clamped = AudioEQ.clampGain(gain)
        if clamped > 0 { return "+\(Int(round(clamped)))" }
        if clamped < 0 { return "−\(Int(round(abs(clamped))))" }
        return "0"
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
