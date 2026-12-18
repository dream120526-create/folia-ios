import Foundation
import AVFoundation

// MARK: - 自定义样本级 DSP（上游无对应公开 AU 节点的效果在此实现）
// 曲线/参数行为对齐上游 src/services/audioEffects：
//   highpass/lowpass 二阶 Butterworth 双二阶；drive tanh 饱和；crush 阶梯量化；
//   wow 慢 LFO 调制短延迟；noise 黑胶底噪；width 立体声 mid/side 宽度矩阵。
// punch(压缩)/space(混响) 由 AudioEffectChain 内的 AU 节点承担。

final class SignalDsp {
    private var driveAmount: Double = 0
    private var crushAmount: Double = 0
    private var wowAmount: Double = 0
    private var noiseAmount: Double = 0
    private var width: Double = 0
    private var highpassFreq: Double = 20
    private var lowpassFreq: Double = 20000
    private var sampleRate: Double = 44100
    private var enabled: Bool = false

    private let hp = BiquadFilter()
    private let lp = BiquadFilter()

    // wow 延迟线（状态跨缓冲保持）
    private var wowBuffer: [Float] = []
    private var wowWriteIndex: Int = 0
    private var wowPhase: Double = 0

    func configure(effects: AudioEffectSettings, sampleRate: Double, enabled: Bool) {
        self.enabled = enabled
        self.sampleRate = sampleRate
        driveAmount = effects.value(.drive)
        crushAmount = effects.value(.crush)
        wowAmount = effects.value(.wow)
        noiseAmount = effects.value(.noise)
        width = effects.value(.width)
        highpassFreq = effects.value(.highpass)
        lowpassFreq = effects.value(.lowpass)
        if wowAmount == 0 {
            wowBuffer.removeAll(keepingCapacity: true)
            wowWriteIndex = 0
        }
    }

    func process(buffer: AVAudioPCMBuffer) {
        guard enabled, let channels = buffer.floatChannelData else { return }
        let channelCount = Int(buffer.format.channelCount)
        let frameCount = Int(buffer.frameLength)
        guard channelCount > 0, frameCount > 0 else { return }

        // 滤波在最前（对齐上游 highpass → lowpass）。
        if highpassFreq > 20 {
            hp.configure(freq: highpassFreq, q: 0.7, sampleRate: sampleRate, highPass: true)
            applyBiquad(hp, channels: channels, count: channelCount, frames: frameCount)
        }
        if lowpassFreq < 20000 {
            lp.configure(freq: lowpassFreq, q: 0.7, sampleRate: sampleRate, highPass: false)
            applyBiquad(lp, channels: channels, count: channelCount, frames: frameCount)
        }

        if driveAmount > 0 {
            applyDrive(channels: channels, count: channelCount, frames: frameCount, amount: driveAmount)
        }
        if crushAmount > 0 {
            applyCrush(channels: channels, count: channelCount, frames: frameCount, amount: crushAmount)
        }
        if width != 0 {
            applyWidth(channels: channels, count: channelCount, frames: frameCount, width: width)
        }
        if noiseAmount > 0 {
            applyNoise(channels: channels, count: channelCount, frames: frameCount, amount: noiseAmount)
        }
        if wowAmount > 0 {
            applyWow(channels: channels, count: channelCount, frames: frameCount, amount: wowAmount)
        }
    }

    // MARK: - 双二阶滤波器（RBJ Cookbook，Butterworth）

    private final class BiquadFilter {
        private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        private var x1: [Float] = [], x2: [Float] = [], y1: [Float] = [], y2: [Float] = []

        func configure(freq: Double, q: Double, sampleRate: Double, highPass: Bool) {
            let omega = 2 * .pi * freq / sampleRate
            let cosW = cos(omega)
            let sinW = sin(omega)
            let alpha = sinW / (2 * q)
            let a0 = 1 + alpha

            if highPass {
                b0 = (1 + cosW) / 2 / a0
                b1 = -(1 + cosW) / a0
                b2 = (1 + cosW) / 2 / a0
            } else {
                b0 = (1 - cosW) / 2 / a0
                b1 = (1 - cosW) / a0
                b2 = (1 - cosW) / 2 / a0
            }
            a1 = -2 * cosW / a0
            a2 = (1 - alpha) / a0
        }

        func process(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
            if x1.count != count {
                x1 = [Float](repeating: 0, count: count)
                x2 = [Float](repeating: 0, count: count)
                y1 = [Float](repeating: 0, count: count)
                y2 = [Float](repeating: 0, count: count)
            }
            for ch in 0..<count {
                let samples = channels[ch]
                for i in 0..<frames {
                    let x = Double(samples[i])
                    let y = b0 * x + b1 * Double(x1[ch]) + b2 * Double(x2[ch])
                        - a1 * Double(y1[ch]) - a2 * Double(y2[ch])
                    x2[ch] = x1[ch]; x1[ch] = Float(x)
                    y2[ch] = y1[ch]; y1[ch] = Float(y)
                    samples[i] = Float(y)
                }
            }
        }
    }

    private func applyBiquad(_ filter: BiquadFilter, channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        filter.process(channels: channels, count: count, frames: frames)
    }

    // MARK: - Drive 饱和（tanh 塑形 + 响度补偿）

    static func saturationCurve(amount: Double, count: Int = 1024) -> [Float] {
        let shape = 1.0 + amount * 4.0
        let scale = tanh(shape)
        guard scale > 1e-6 else { return [Float](repeating: 0, count: count) }
        return (0..<count).map { i in
            let x = Float(Double(i) / Double(count - 1) * 2.0 - 1.0)
            return Float(tanh(shape * Double(x)) / scale)
        }
    }

    private func applyDrive(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, amount: Double) {
        let curve = SignalDsp.saturationCurve(amount: amount)
        let curveCount = curve.count
        for ch in 0..<count {
            let samples = channels[ch]
            for i in 0..<frames {
                let v = samples[i]
                let idx = Int((Double(v) * 0.5 + 0.5) * Double(curveCount - 1)).clamped(to: 0...curveCount - 1)
                samples[i] = curve[idx]
            }
        }
    }

    // MARK: - Crush 比特/阶梯量化

    static func crushSteps(amount: Double) -> Int {
        let bits = 16.0 - sqrt(max(0, amount)) * 12.0
        return max(2, Int(pow(2.0, max(1.0, bits - 1.0))))
    }

    private func applyCrush(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, amount: Double) {
        let steps = SignalDsp.crushSteps(amount: amount)
        for ch in 0..<count {
            let samples = channels[ch]
            for i in 0..<frames {
                let v = Double(samples[i])
                samples[i] = Float(round(v * Double(steps)) / Double(steps))
            }
        }
    }

    // MARK: - Width 立体声宽度矩阵

    private func applyWidth(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, width: Double) {
        guard width != 0, frames > 0, count >= 2 else { return }
        let direct = (1.0 + width) / 2.0
        let cross = (1.0 - width) / 2.0
        let left = channels[0]
        let right = channels[1]
        for i in 0..<frames {
            let l = Double(left[i])
            let r = Double(right[i])
            left[i] = Float(direct * l + cross * r)
            right[i] = Float(cross * l + direct * r)
        }
    }

    // MARK: - Noise 黑胶底噪

    private func applyNoise(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, amount: Double) {
        let gain = pow(max(0, amount), 1.4) * 0.55
        for ch in 0..<count {
            let samples = channels[ch]
            for i in 0..<frames {
                let hiss = Double.random(in: -1...1) * 0.12
                samples[i] += Float(hiss * gain)
            }
        }
    }

    // MARK: - Wow 慢 LFO 调制短延迟

    private func applyWow(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, amount: Double) {
        let baseDelay = 0.012
        let maxDepth = amount * 0.0045
        let flutterDepth = amount * 0.0006
        let capacity = max(1, Int((baseDelay + maxDepth) * sampleRate) + 16)
        if wowBuffer.count != capacity {
            wowBuffer = [Float](repeating: 0, count: capacity)
            wowWriteIndex = 0
        }
        let wet = min(0.5, amount)
        for ch in 0..<count {
            let samples = channels[ch]
            for i in 0..<frames {
                wowPhase += 1.0 / sampleRate
                let wowLfo = sin(2 * .pi * 0.7 * wowPhase)
                let flutter = sin(2 * .pi * 6.8 * wowPhase)
                let delaySec = baseDelay + maxDepth * Double(wowLfo) + flutterDepth * Double(flutter)
                let delaySamples = max(0, Int(delaySec * sampleRate))
                let readIndex = (wowWriteIndex - delaySamples + capacity) % capacity
                let delayed = wowBuffer[readIndex]
                wowBuffer[wowWriteIndex] = samples[i]
                wowWriteIndex = (wowWriteIndex + 1) % capacity
                samples[i] = Float(Double(samples[i]) * (1 - wet) + Double(delayed) * wet)
            }
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
