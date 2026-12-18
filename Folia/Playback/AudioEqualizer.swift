import Foundation
import AVFoundation

// MARK: - 完整 EQ/效果链（十段 AVAudioUnitEQ + AU 效果链 + 样本级 DSP）
// 对齐上游 audioEqualizerGraph / audioEffects：十段 Q=1.4，截止频率不超过奈奎斯特×0.475；
// 增益归一化 ±12dB；关闭时各段增益归零、整链旁路。设置经 SettingsStore 键 "audio.equalizer" 即时重配。

final class AudioEqualizer {
    let eqNode: AVAudioUnitEQ
    let chain: AudioEffectChain
    let dsp: SignalDsp
    private let sampleRate: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        eqNode = AVAudioUnitEQ(numberOfBands: AudioEQ.bandFrequencies.count)
        chain = AudioEffectChain(sampleRate: sampleRate)
        dsp = SignalDsp()
    }

    func apply(_ settings: AudioEqualizerSettings) {
        eqNode.bypass = !settings.enabled
        let gains = AudioEQ.normalizeGains(settings.gains)

        for (index, band) in eqNode.bands.enumerated() {
            let rawFreq = AudioEQ.bandFrequencies[index]
            band.frequency = Float(min(rawFreq, sampleRate * 0.475))
            band.bandwidth = 1.4
            band.gain = settings.enabled ? Float(AudioEQ.clampGain(gains[index])) : 0
            switch AudioEQ.bandShape(index) {
            case .lowShelf: band.filterType = .lowShelf
            case .peaking: band.filterType = .parametric
            case .highShelf: band.filterType = .highShelf
            }
            band.bypass = false
        }

        chain.apply(effects: settings.effects, enabled: settings.enabled)
        dsp.configure(effects: settings.effects, sampleRate: sampleRate, enabled: settings.enabled)
    }
}
