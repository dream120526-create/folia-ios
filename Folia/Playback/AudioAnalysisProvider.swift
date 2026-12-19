import Foundation
import Combine
import AVFoundation
import Accelerate

// MARK: - 音频分析提供者
// vDSP FFT 提取频段能量 / 频谱 / 音频功率；能量通量 onset 检测产出 beat/downbeat 事件。
// 分析在后台队列计算，结果发布到主线程；tap 回调不阻塞音频线程。

@MainActor
final class AudioAnalysisProvider: AudioAnalysisProviding {

    let powerPublisher: AnyPublisher<Double, Never>
    let bandsPublisher: AnyPublisher<AudioBandsSnapshot, Never>
    let beatPublisher: AnyPublisher<BeatEvent, Never>

    private let powerSubject = CurrentValueSubject<Double, Never>(0)
    private let bandsSubject = CurrentValueSubject<AudioBandsSnapshot, Never>(.silent)
    private let beatSubject = PassthroughSubject<BeatEvent, Never>()

    private(set) var power: Double = 0
    private(set) var bands: AudioBandsSnapshot = .silent

    /// 最近节拍时刻（秒，按播放顺序，上限 16），供 automix 拍点对齐。
    private(set) var recentBeatTimes: [Double] = []
    /// 由最近节拍间隔估计的 BPM（证据不足为 nil）。
    private(set) var estimatedBpm: Double?

    private let analysisQueue = DispatchQueue(label: "folia.analysis")
    private var fftSetup: FFTSetup?
    private let fftSize = 1024
    private let tracker = BeatTracker()
    private var sampleRate: Double = 44_100
    /// 切歌代次：reset() 递增；分析队列里迟到的旧曲结果回主线程时不匹配即丢弃，拍点不混入新曲。
    private let generationLock = NSLock()
    private var generationValue = 0
    private var analysisGeneration: Int {
        get { generationLock.lock(); defer { generationLock.unlock() }; return generationValue }
        set { generationLock.lock(); generationValue = newValue; generationLock.unlock() }
    }

    init() {
        powerPublisher = powerSubject.eraseToAnyPublisher()
        bandsPublisher = bandsSubject.eraseToAnyPublisher()
        beatPublisher = beatSubject.eraseToAnyPublisher()
        let log2n = vDSP_Length(log2(Double(fftSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    }

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    /// 切歌后清空节拍历史，避免上一曲拍点残留影响 automix 对齐。
    /// tracker 状态收敛到 analysisQueue 串行访问（与 detect 互斥），并递增代次丢弃已在途的旧曲结果。
    func reset() {
        analysisGeneration &+= 1
        recentBeatTimes.removeAll()
        estimatedBpm = nil
        analysisQueue.async { [weak self] in
            self?.tracker.reset()
        }
    }

    /// 引擎在 mixer tap 回调中调用（音频线程）。内部转后台队列计算，主线程发布。
    /// - Parameters:
    ///   - buffer: 最新音频缓冲
    ///   - position: 当前听到的播放进度（秒）
    func process(buffer: AVAudioPCMBuffer, position: Double) {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        guard let source = buffer.floatChannelData?[0] else { return }

        let rate = buffer.format.sampleRate
        let generation = analysisGeneration

        var mono = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount { mono[i] = source[i] }
        let power = Self.rms(mono)

        analysisQueue.async { [weak self] in
            guard let self else { return }
            let magnitudes = self.fftMagnitudes(mono: mono)
            let bands = AnalysisBands.snapshot(
                magnitudes: magnitudes,
                sampleRate: rate,
                fftSize: self.fftSize
            )
            let energy = bands.bass + bands.lowMid + bands.mid
            let beat = self.tracker.detect(time: position, energy: Float(energy))

            DispatchQueue.main.async {
                // 旧曲迟到的分析结果：切歌 reset 已递增代次，直接丢弃（不写拍点、不发布）。
                guard self.analysisGeneration == generation else { return }
                self.power = power
                self.bands = bands
                self.powerSubject.send(power)
                self.bandsSubject.send(bands)
                if let beat {
                    self.recentBeatTimes.append(beat.timeSec)
                    if self.recentBeatTimes.count > 16 { self.recentBeatTimes.removeFirst() }
                    self.estimatedBpm = AutomixAnalyzer.bpm(fromOnsets: self.recentBeatTimes)
                    self.beatSubject.send(beat)
                }
            }
        }
    }

    // MARK: - FFT

    private func fftMagnitudes(mono: [Float]) -> [Float] {
        guard let setup = fftSetup else { return [] }
        let n = fftSize
        let log2n = vDSP_Length(log2(Double(n)))

        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(0))

        var padded = [Float](repeating: 0, count: n)
        let count = min(mono.count, n)
        for i in 0..<count { padded[i] = mono[i] }
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(&padded, 1, &window, 1, &windowed, 1, vDSP_Length(n))

        var packedRe = [Float](repeating: 0, count: n / 2)
        var packedIm = [Float](repeating: 0, count: n / 2)
        for i in 0..<n / 2 {
            packedRe[i] = windowed[2 * i]
            packedIm[i] = windowed[2 * i + 1]
        }

        var split = DSPSplitComplex(realp: &packedRe, imagp: &packedIm)
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))

        var magnitudes = [Float](repeating: 0, count: n / 2 + 1)
        magnitudes[0] = abs(packedRe[0])
        magnitudes[n / 2] = abs(packedIm[0])
        for i in 1..<n / 2 {
            magnitudes[i] = sqrt(packedRe[i] * packedRe[i] + packedIm[i] * packedIm[i])
        }
        return magnitudes
    }

    private static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return sqrt(Double(sum / Float(samples.count)))
    }
}
