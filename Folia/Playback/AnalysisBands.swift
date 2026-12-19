import Foundation

// MARK: - 频段映射纯逻辑（不依赖播放引擎，便于单测）
// 频段划分对齐 Core 契约：bass 20-150Hz / lowMid 150-400 / mid 400-1200 /
// vocal 1000-3500 / treble 3500+。

public enum AnalysisBands {

    public static let bassLow: Double = 20
    public static let bassHigh: Double = 150
    public static let lowMidHigh: Double = 400
    public static let midHigh: Double = 1200
    public static let vocalHigh: Double = 3500

    /// 频率 → FFT bin 下标（zrip 输出，bin i 对应 f = i·fs/N）。
    public static func binIndex(for frequency: Double, sampleRate: Double, fftSize: Int) -> Int {
        guard sampleRate > 0, fftSize > 0 else { return 0 }
        let bin = Int(round(frequency * Double(fftSize) / sampleRate))
        return max(0, bin)
    }

    /// 某频段覆盖的 bin 区间。
    public static func binRange(
        lowHz: Double,
        highHz: Double,
        sampleRate: Double,
        fftSize: Int
    ) -> Range<Int> {
        let low = binIndex(for: lowHz, sampleRate: sampleRate, fftSize: fftSize)
        let high = binIndex(for: highHz, sampleRate: sampleRate, fftSize: fftSize)
        let upper = max(low, high)
        return low..<max(low + 1, upper + 1)
    }

    /// 频段平均幅度（已归一化到 0...1）。
    public static func bandEnergy(
        magnitudes: [Float],
        lowHz: Double,
        highHz: Double,
        sampleRate: Double,
        fftSize: Int
    ) -> Double {
        guard !magnitudes.isEmpty else { return 0 }
        let range = binRange(lowHz: lowHz, highHz: highHz, sampleRate: sampleRate, fftSize: fftSize)
        let clamped = range.lowerBound..<min(range.upperBound, magnitudes.count)
        guard clamped.lowerBound < clamped.upperBound else { return 0 }
        var sum: Float = 0
        for i in clamped.lowerBound..<clamped.upperBound { sum += magnitudes[i] }
        let mean = sum / Float(clamped.count)
        // 归一化：幅度按 FFT 半长缩放，再以 4 倍增益压到 0...1。
        let normalized = mean / Float(fftSize / 2) * 4
        return min(1, max(0, Double(normalized)))
    }

    /// 由 FFT 幅度构造频段快照 + 降采样频谱。
    public static func snapshot(
        magnitudes: [Float],
        sampleRate: Double,
        fftSize: Int,
        spectrumBins: Int = 64
    ) -> AudioBandsSnapshot {
        let bass = bandEnergy(magnitudes: magnitudes, lowHz: bassLow, highHz: bassHigh,
                              sampleRate: sampleRate, fftSize: fftSize)
        let lowMid = bandEnergy(magnitudes: magnitudes, lowHz: bassHigh, highHz: lowMidHigh,
                                sampleRate: sampleRate, fftSize: fftSize)
        let mid = bandEnergy(magnitudes: magnitudes, lowHz: lowMidHigh, highHz: midHigh,
                             sampleRate: sampleRate, fftSize: fftSize)
        let vocal = bandEnergy(magnitudes: magnitudes, lowHz: midHigh, highHz: vocalHigh,
                              sampleRate: sampleRate, fftSize: fftSize)
        let treble = bandEnergy(magnitudes: magnitudes, lowHz: vocalHigh, highHz: sampleRate / 2,
                                sampleRate: sampleRate, fftSize: fftSize)

        var spectrum: [UInt8] = []
        guard spectrumBins > 0, !magnitudes.isEmpty else {
            return AudioBandsSnapshot(bass: bass, lowMid: lowMid, mid: mid, vocal: vocal,
                                     treble: treble, spectrum: spectrum)
        }
        let usable = min(magnitudes.count, fftSize / 2 + 1)
        let binPerBucket = max(1, usable / spectrumBins)
        for bucket in 0..<spectrumBins {
            let start = bucket * binPerBucket
            let end = min(start + binPerBucket, usable)
            guard start < end else { spectrum.append(0); continue }
            var sum: Float = 0
            for i in start..<end { sum += magnitudes[i] }
            let mean = sum / Float(end - start)
            let level = UInt8(max(0, min(255, mean / Float(fftSize / 2) * 255)))
            spectrum.append(level)
        }
        return AudioBandsSnapshot(bass: bass, lowMid: lowMid, mid: mid, vocal: vocal,
                                  treble: treble, spectrum: spectrum)
    }
}

// MARK: - 节拍跟踪（纯状态机；能量通量 onset 检测，对齐上游 beatFx 信号语义）

final class BeatTracker {

    /// 弱拍强度下限（对齐上游 BEAT_FX_WEAK_BEAT_FLOOR = 0.35）。
    private let weakBeatFloor: Double = 0.35
    private let minInterval: Double = 0.25
    private let historyLimit = 43
    /// 预热帧数：基线未稳定前只累积、不发拍，避免空历史首帧误触发。
    private let warmUpFrames = 4
    private var history: [Float] = []
    private var lastBeatTime: Double = -.infinity
    private var beatCount = 0

    /// 输入当前播放时间与帧能量，命中节拍返回事件；否则 nil。
    func detect(time: Double, energy: Float) -> BeatEvent? {
        let avg = history.reduce(0, +) / Float(max(1, history.count))
        let variance = history.map { ($0 - avg) * ($0 - avg) }.reduce(0, +) / Float(max(1, history.count))
        let std = sqrt(variance)
        // 基线取历史中位数：onset 是离群尖峰，不应抬高稳态电平。均值基线会被自身累积的拍点顶上去，
        // 阈值随之升高而漏检后续稳态节拍（与上游 envelope 仅送估计器、不做逐帧均值门限的口径一致）。
        let baseline: Double
        if history.isEmpty {
            baseline = Double(avg)
        } else {
            baseline = Double(history.sorted()[history.count / 2])
        }
        let flux = max(0, Double(energy) - baseline)

        history.append(energy)
        if history.count > historyLimit { history.removeFirst() }

        let threshold = baseline + 1.5 * Double(std)
        guard history.count > warmUpFrames,
              time - lastBeatTime >= minInterval,
              flux > threshold, flux > 0.01 else { return nil }

        lastBeatTime = time
        beatCount += 1
        let impact = min(1, flux / (Double(avg) + Double(std) + 0.01))
        let strength = weakBeatFloor + (1 - weakBeatFloor) * impact
        // 4/4 拍：每 4 拍首拍为 downbeat（对齐上游 barPos 语义）。
        let isDownbeat = beatCount % 4 == 1
        return BeatEvent(timeSec: time, strength: strength, isDownbeat: isDownbeat)
    }

    func reset() {
        history.removeAll()
        lastBeatTime = -.infinity
        beatCount = 0
    }
}
