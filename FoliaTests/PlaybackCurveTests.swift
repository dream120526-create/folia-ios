import XCTest
@testable import Folia

final class PlaybackCurveTests: XCTestCase {

    // MARK: - 等功率 crossfade

    func testEqualPowerEndpoints() {
        XCTAssertEqual(CrossfadeCurve.outGain(progress: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(CrossfadeCurve.inGain(progress: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(CrossfadeCurve.outGain(progress: 1), 0, accuracy: 0.0001)
        XCTAssertEqual(CrossfadeCurve.inGain(progress: 1), 1, accuracy: 0.0001)
    }

    func testEqualPowerMidpointUnity() {
        let p = 0.5
        let out = CrossfadeCurve.outGain(progress: Double(p))
        let inGain = CrossfadeCurve.inGain(progress: Double(p))
        // 等功率：两路平方和 ≈ 1（中点各 √2/2）。
        let sumOfSquares = Double(out * out) + Double(inGain * inGain)
        XCTAssertEqual(sumOfSquares, 1, accuracy: 0.001)
        XCTAssertEqual(Double(out), Double(inGain), accuracy: 0.001)
    }

    func testHeadroomAttenuationEdgesAreOne() {
        XCTAssertEqual(CrossfadeCurve.headroomAttenuation(progress: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(CrossfadeCurve.headroomAttenuation(progress: 1), 1, accuracy: 0.0001)
        let middle = CrossfadeCurve.headroomAttenuation(progress: 0.5)
        XCTAssertLessThanOrEqual(middle, 1)
        XCTAssertGreaterThan(middle, 0.8)
    }

    // MARK: - 时长收敛

    func testClampCrossfadeSeconds() {
        XCTAssertEqual(CrossfadeCurve.clampCrossfade(seconds: 0), 0)
        XCTAssertEqual(CrossfadeCurve.clampCrossfade(seconds: -3), 0)
        XCTAssertEqual(CrossfadeCurve.clampCrossfade(seconds: 5), 5)
        XCTAssertEqual(CrossfadeCurve.clampCrossfade(seconds: 99), CrossfadeCurve.maximumSeconds)
        XCTAssertEqual(CrossfadeCurve.clampCrossfade(seconds: .nan), 0)
    }
}

final class AnalysisBandTests: XCTestCase {

    func testBinIndexMapping() {
        let sampleRate = 44_100.0
        let fftSize = 1024
        // 20Hz 落在最低 bin；3500Hz 落在中高频 bin。
        let bassBin = AnalysisBands.binIndex(for: 20, sampleRate: sampleRate, fftSize: fftSize)
        let trebleBin = AnalysisBands.binIndex(for: 3500, sampleRate: sampleRate, fftSize: fftSize)
        XCTAssertEqual(bassBin, 0)
        XCTAssertGreaterThan(trebleBin, 70)
        XCTAssertLessThan(trebleBin, 90)
    }

    func testBandEnergyZeroForEmptyMagnitudes() {
        let energy = AnalysisBands.bandEnergy(
            magnitudes: [], lowHz: 20, highHz: 150,
            sampleRate: 44_100, fftSize: 1024
        )
        XCTAssertEqual(energy, 0, accuracy: 0.0001)
    }

    func testSnapshotSpectrumLengthAndBands() {
        let magnitudes = [Float](repeating: 0.5, count: 513)
        let snapshot = AnalysisBands.snapshot(
            magnitudes: magnitudes,
            sampleRate: 44_100,
            fftSize: 1024,
            spectrumBins: 64
        )
        XCTAssertEqual(snapshot.spectrum.count, 64)
        XCTAssertGreaterThanOrEqual(snapshot.bass, 0)
        XCTAssertLessThanOrEqual(snapshot.treble, 1)
    }

    func testBeatTrackerEmitsBeatAndDownbeat() {
        var tracker = BeatTracker()
        // 建立平稳基线。
        for i in 0..<20 {
            _ = tracker.detect(time: 0.01 * Double(i), energy: 0.2)
        }
        let first = tracker.detect(time: 3.0, energy: 1.0)
        XCTAssertNotNil(first)
        XCTAssertTrue(first?.isDownbeat == true)
        XCTAssertGreaterThanOrEqual(first?.strength ?? 0, 0.35)
        XCTAssertLessThanOrEqual(first?.strength ?? 1, 1)

        // 后续三拍非 downbeat，第四拍再次 downbeat。
        var beatCount = 0
        var downbeats = 0
        for i in 0..<4 {
            guard let beat = tracker.detect(time: 3.3 + 0.3 * Double(i), energy: 0.9) else { continue }
            beatCount += 1
            if beat.isDownbeat { downbeats += 1 }
        }
        XCTAssertEqual(beatCount, 4)
        XCTAssertEqual(downbeats, 1)
    }

    func testBeatTrackerSuppressesRapidSuccession() {
        var tracker = BeatTracker()
        for i in 0..<20 {
            _ = tracker.detect(time: 0.01 * Double(i), energy: 0.2)
        }
        _ = tracker.detect(time: 3.0, energy: 1.0)
        // 0.1s 内的第二次冲击被最小间隔抑制。
        let suppressed = tracker.detect(time: 3.1, energy: 1.0)
        XCTAssertNil(suppressed)
    }
}
