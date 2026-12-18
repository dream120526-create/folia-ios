import Foundation
import AVFoundation

// MARK: - 九效果中的 AU 节点部分（压缩、混响）
// 信号流顺序对齐上游 effectChain：滤波 → drive/crush/wow/width/noise → punch(压缩) → space(混响)。
// highpass/lowpass 二阶滤波与 drive/crush/wow/noise/width 由 SignalDsp 样本级实现。

final class AudioEffectChain {
    let dynamics: AVAudioUnitDynamicsProcessor
    let reverb: AVAudioUnitReverb

    private let sampleRate: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        dynamics = AVAudioUnitDynamicsProcessor()
        reverb = AVAudioUnitReverb()
        reverb.loadFactoryPreset(.largeHall)
        reverb.wetDryMix = 0
        dynamics.attackTime = 0.008
        dynamics.releaseTime = 0.18
    }

    func apply(effects: AudioEffectSettings, enabled: Bool) {
        // punch 压缩：阈值 −6−punch×26 dB；比率 1+punch×7；attack 8ms / release 180ms；补偿增益 punch×3 dB
        let punch = effects.value(.punch)
        dynamics.bypass = !enabled || punch <= 0
        dynamics.threshold = Float(-6 - punch * 26)
        dynamics.expansionRatio = Float(1 + punch * 7)
        dynamics.masterGain = Float(pow(10.0, (punch * 3) / 20.0))

        // space 混响：wet=amount×0.75，dry=1−amount×0.2（Reverb 节点 wetDryMix 取 wet 比例）
        let space = effects.value(.space)
        reverb.bypass = !enabled || space <= 0
        reverb.wetDryMix = Float(space * 0.75 * 100)
    }
}
