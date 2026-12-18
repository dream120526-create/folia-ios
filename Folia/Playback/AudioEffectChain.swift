import Foundation
import AVFoundation

// MARK: - 九效果中的 AU 节点部分（混响）
// 信号流顺序对齐上游 effectChain：滤波 → drive/crush/wow/width/noise → punch(压缩) → space(混响)。
// highpass/lowpass 二阶滤波与 drive/crush/wow/noise/width/punch(压缩) 由 SignalDsp 样本级实现：
// AVFoundation 无公开 DynamicsProcessor 类型包装，系统 AU 仅支持异步实例化，不适合同步引擎图。

final class AudioEffectChain {
    let reverb: AVAudioUnitReverb

    init(sampleRate: Double) {
        _ = sampleRate
        reverb = AVAudioUnitReverb()
        reverb.loadFactoryPreset(.largeHall)
        reverb.wetDryMix = 0
    }

    func apply(effects: AudioEffectSettings, enabled: Bool) {
        // space 混响：wet=amount×0.75，dry=1−amount×0.2（Reverb 节点 wetDryMix 取 wet 比例）
        let space = effects.value(.space)
        reverb.bypass = !enabled || space <= 0
        reverb.wetDryMix = Float(space * 0.75 * 100)
    }
}
