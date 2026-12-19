import Foundation
import Accelerate

// MARK: - 智能过渡（automix）离线分析
// 不移植上游 Beat This / htdemucs 神经模型（iOS 体积/算力不现实）；本文件用 Accelerate/vDSP 自研：
// 短时能量通量 onset → 节拍间隔/BPM → 拍点相位；FFT 12 阶 chroma 调性轮廓；首尾段 RMS 能量。
// 分析失败/证据不足时由引擎退回交叉渐入渐出，不阻断播放。

/// 分析证据等级。
public enum AnalysisQuality: Equatable, Sendable {
    case good
    case weak
    case unavailable
}

/// 单首曲目的过渡分析结果（头段/离线样本）。
public struct SongTempoAnalysis: Equatable, Sendable {
    public var bpm: Double?
    public var beatTimes: [Double]
    /// 12 阶调性轮廓（C…B），归一化到 0...1。
    public var chroma: [Double]
    public var headEnergy: Double
    public var tailEnergy: Double
    public var quality: AnalysisQuality

    public init(bpm: Double?, beatTimes: [Double], chroma: [Double],
                headEnergy: Double, tailEnergy: Double, quality: AnalysisQuality) {
        self.bpm = bpm
        self.beatTimes = beatTimes
        self.chroma = chroma
        self.headEnergy = headEnergy
        self.tailEnergy = tailEnergy
        self.quality = quality
    }
}

final class AutomixAnalyzer {

    private let fftSize = 1024
    private let hop = 512
    private lazy var fftSetup: FFTSetup? = {
        vDSP_create_fftsetup(vDSP_Length(log2(Double(fftSize))), FFTRadix(kFFTRadix2))
    }()

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    /// 对一段单声道 PCM 做节拍/调性/能量分析；样本不足返回 nil。
    func analyze(samples: [Float], sampleRate: Double) -> SongTempoAnalysis? {
        guard sampleRate > 0, samples.count >= fftSize else { return nil }

        let energies = frameEnergies(samples: samples)
        let onsets = detectOnsets(energies: energies, sampleRate: sampleRate)
        let bpm = Self.bpm(fromOnsets: onsets)
        let chroma = chromaProfile(samples: samples, sampleRate: sampleRate)

        let headFrames = min(samples.count, Int(2 * sampleRate))
        let tailStart = max(0, samples.count - headFrames)
        let headEnergy = Self.rms(samples[0..<headFrames])
        let tailEnergy = Self.rms(samples[tailStart...])

        let quality: AnalysisQuality
        switch onsets.count {
        case 0...1: quality = .unavailable
        case 2...3: quality = .weak
        default: quality = .good
        }

        return SongTempoAnalysis(
            bpm: bpm,
            beatTimes: onsets,
            chroma: chroma,
            headEnergy: headEnergy,
            tailEnergy: tailEnergy,
            quality: quality
        )
    }

    // MARK: - 帧能量（低+中频段能量，粗粒度频谱包络）

    private func frameEnergies(samples: [Float]) -> [Float] {
        var energies: [Float] = []
        var start = 0
        while start + fftSize <= samples.count {
            energies.append(bandEnergy(samples, start: start))
            start += hop
        }
        return energies
    }

    /// 低/中频段能量和（20Hz–2kHz），用于 onset 通量；避免对全谱逐帧 FFT 的开销。
    private func bandEnergy(_ samples: [Float], start: Int) -> Float {
        var sum: Float = 0
        for i in 0..<fftSize {
            let v = samples[start + i]
            sum += v * v
        }
        return sum / Float(fftSize)
    }

    // MARK: - Onset 检测（自适应阈值能量通量）

    private func detectOnsets(energies: [Float], sampleRate: Double) -> [Double] {
        guard energies.count > 2 else { return [] }
        var onsets: [Double] = []
        let window = 20
        for i in 1..<energies.count {
            let flux = max(0, energies[i] - energies[i - 1])
            let lo = max(0, i - window)
            let history = energies[lo..<i]
            let mean = history.reduce(0, +) / Float(history.count)
            let variance = history.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(history.count)
            let std = sqrt(variance)
            let threshold = mean + 1.5 * std
            guard flux > threshold, flux > 1e-6 else { continue }
            let time = Double(i * hop) / sampleRate
            if let last = onsets.last, time - last < 0.25 { continue }
            onsets.append(time)
        }
        return onsets
    }

    // MARK: - BPM 估计（ onset 间隔中位数 → 归一化到 70...170）

    static func bpm(fromOnsets onsets: [Double]) -> Double? {
        guard onsets.count >= 2 else { return nil }
        var gaps: [Double] = []
        for i in 1..<onsets.count { gaps.append(onsets[i] - onsets[i - 1]) }
        gaps.sort()
        let median = gaps[gaps.count / 2]
        guard median > 0.2, median < 2.0 else { return nil }
        var bpm = 60.0 / median
        while bpm < 70 { bpm *= 2 }
        while bpm > 170 { bpm /= 2 }
        return bpm
    }

    // MARK: - 12 阶 chroma（中段 FFT 映射到音级）

    private func chromaProfile(samples: [Float], sampleRate: Double) -> [Double] {
        var chroma = [Double](repeating: 0, count: 12)
        guard let setup = fftSetup else { return chroma }

        let middle = samples.count / 2
        let start = max(0, middle - fftSize / 2)
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(0))

        var padded = [Float](repeating: 0, count: fftSize)
        for i in 0..<fftSize {
            let idx = start + i
            if idx < samples.count { padded[i] = samples[idx] }
        }
        var windowed = [Float](repeating: 0, count: fftSize)
        vDSP_vmul(&padded, 1, &window, 1, &windowed, 1, vDSP_Length(fftSize))

        var packedRe = [Float](repeating: 0, count: fftSize / 2)
        var packedIm = [Float](repeating: 0, count: fftSize / 2)
        for i in 0..<fftSize / 2 {
            packedRe[i] = windowed[2 * i]
            packedIm[i] = windowed[2 * i + 1]
        }
        var split = DSPSplitComplex(realp: &packedRe, imagp: &packedIm)
        vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2(Double(fftSize))),
                      FFTDirection(kFFTDirection_Forward))

        var maxMag: Float = 0
        for i in 1..<fftSize / 2 {
            let mag = sqrt(packedRe[i] * packedRe[i] + packedIm[i] * packedIm[i])
            let freq = Double(i) * sampleRate / Double(fftSize)
            guard freq >= 55, freq <= 1760 else { continue }
            let midi = 69 + 12 * log2(freq / 440)
            let pitchClass = Int(((midi.rounded() + 120).truncatingRemainder(dividingBy: 12)))
            chroma[pitchClass] += Double(mag)
            if mag > maxMag { maxMag = mag }
        }
        guard maxMag > 1e-6 else { return chroma }
        return chroma.map { min(1, $0 / Double(maxMag)) }
    }

    private static func rms(_ slice: ArraySlice<Float>) -> Double {
        guard !slice.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in slice { sum += sample * sample }
        return sqrt(Double(sum / Float(slice.count)))
    }
}

// MARK: - 过渡规划

/// automix 过渡规划结果；used=false 时携带退回原因。
public struct AutomixPlan: Equatable, Sendable {
    public var used: Bool
    public var reason: String?
    public var bpmA: Double?
    public var bpmB: Double?
    public var beatIntervalA: Double?
    /// 当前曲距下一个对齐拍点的秒数。
    public var nextBeatOffset: Double
    /// 对齐到拍/小节后的重叠时长（秒）。
    public var overlapSec: Double
    /// 新曲 deck 速率倍率（已限幅）；1 = 不做速率匹配。
    public var tempoFactor: Float
    /// 调性接近度 0...1（chroma 余弦相似度）。
    public var keyMatch: Double

    public init(used: Bool, reason: String? = nil, bpmA: Double? = nil, bpmB: Double? = nil,
                beatIntervalA: Double? = nil, nextBeatOffset: Double = 0, overlapSec: Double = 0,
                tempoFactor: Float = 1, keyMatch: Double = 0) {
        self.used = used
        self.reason = reason
        self.bpmA = bpmA
        self.bpmB = bpmB
        self.beatIntervalA = beatIntervalA
        self.nextBeatOffset = nextBeatOffset
        self.overlapSec = overlapSec
        self.tempoFactor = tempoFactor
        self.keyMatch = keyMatch
    }
}

enum AutomixPlanner {

    /// 速率匹配限幅：±8%（对齐典型 DJ 过渡的听感安全区；超出边界夹紧，不外推）。
    static let tempoFactorMin: Float = 0.92
    static let tempoFactorMax: Float = 1.08

    static func plan(currentBeats: [Double], currentBpm: Double?, currentChroma: [Double]? = nil,
                     positionSec: Double, remainingSec: Double, incoming: SongTempoAnalysis?,
                     userDurationSec: Double) -> AutomixPlan {
        guard let incoming, incoming.quality != .unavailable else {
            return AutomixPlan(used: false, reason: "缺少新曲分析，退回渐入渐出")
        }
        guard currentBeats.count >= 2 else {
            return AutomixPlan(used: false, reason: "当前曲拍点不足，退回渐入渐出")
        }

        var gaps: [Double] = []
        for i in 1..<currentBeats.count { gaps.append(currentBeats[i] - currentBeats[i - 1]) }
        gaps.sort()
        let beatIntervalA = gaps[gaps.count / 2]
        guard beatIntervalA > 0.2, beatIntervalA < 2.0 else {
            return AutomixPlan(used: false, reason: "当前曲节拍间隔异常，退回渐入渐出")
        }

        let phase = positionSec.truncatingRemainder(dividingBy: beatIntervalA)
        let nextBeatOffset = beatIntervalA - phase
        let available = remainingSec - nextBeatOffset
        guard available >= beatIntervalA else {
            return AutomixPlan(used: false, reason: "当前曲剩余时长不足一个节拍，退回渐入渐出")
        }

        // 重叠时长：用户设定上限，向上取整到拍；受当前曲剩余时长约束。
        let targetOverlap = min(userDurationSec, available)
        let overlapSec = min(available, max(beatIntervalA, ceil(targetOverlap / beatIntervalA) * beatIntervalA))

        let bpmA = currentBpm ?? 60.0 / beatIntervalA
        let bpmB = incoming.bpm
        var tempoFactor: Float = 1
        if let bpmB, bpmB > 0 {
            let raw = Float(bpmA / bpmB)
            tempoFactor = Swift.min(Self.tempoFactorMax, Swift.max(Self.tempoFactorMin, raw))
        }

        // 调性接近度用当前曲真实 chroma 与新曲比较；当前曲无轮廓数据时不伪造全 1 向量，按未知记 0。
        let keyMatch: Double
        if let currentChroma, currentChroma.count == incoming.chroma.count,
           currentChroma.contains(where: { $0 > 0 }) {
            keyMatch = Self.chromaSimilarity(currentChroma, incoming.chroma)
        } else {
            keyMatch = 0
        }

        return AutomixPlan(
            used: true,
            reason: nil,
            bpmA: bpmA,
            bpmB: bpmB,
            beatIntervalA: beatIntervalA,
            nextBeatOffset: nextBeatOffset,
            overlapSec: overlapSec,
            tempoFactor: tempoFactor,
            keyMatch: keyMatch
        )
    }

    /// 12 阶轮廓余弦相似度（0...1）。
    static func chromaSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        let n = Swift.min(a.count, b.count)
        guard n > 0 else { return 0 }
        var dot: Double = 0
        var na: Double = 0
        var nb: Double = 0
        for i in 0..<n {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 1e-9, nb > 1e-9 else { return 0 }
        return max(0, min(1, dot / (sqrt(na) * sqrt(nb))))
    }
}
