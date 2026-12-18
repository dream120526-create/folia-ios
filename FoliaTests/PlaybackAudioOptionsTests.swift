import XCTest
@testable import Folia

final class PlaybackAudioOptionsTests: XCTestCase {

    // MARK: - 完整 EQ/效果模型

    func testNormalizeGainsClampAndNonFinite() {
        let raw: [Double] = [20, -20, .nan, 6, -6, 1.5, 0, 0, 0, 0]
        let gains = AudioEQ.normalizeGains(raw)
        XCTAssertEqual(gains[0], 12)
        XCTAssertEqual(gains[1], -12)
        XCTAssertEqual(gains[2], 0)
        XCTAssertEqual(gains[3], 6)
        XCTAssertEqual(gains[4], -6)
    }

    func testPresetAppliesGainsAndEffects() {
        var settings = AudioEqualizerSettings()
        settings.applyMode("lofi")
        XCTAssertEqual(settings.gains, AudioPresets.all[.lofi]!.gains)
        XCTAssertEqual(settings.effects.drive, 0.28, accuracy: 0.001)
        XCTAssertEqual(settings.effects.space, 0.16, accuracy: 0.001)
    }

    func testCustomSlotWriteBack() {
        var settings = AudioEqualizerSettings()
        settings.applyMode("custom1")
        settings.gains = [4, 3, 2, 1, 0, 0, 0, 0, 0, 0]
        settings.effects.drive = 0.5
        settings.writeBackCustomSlot()
        XCTAssertEqual(settings.customSlots[0].gains, settings.gains)
        XCTAssertEqual(settings.customSlots[0].effects.drive, 0.5, accuracy: 0.001)
    }

    func testEffectClamp() {
        XCTAssertEqual(AudioEffects.clamp(.drive, 5), 1)
        XCTAssertEqual(AudioEffects.clamp(.drive, -1), 0)
        XCTAssertEqual(AudioEffects.clamp(.highpass, 50), 50)
        XCTAssertEqual(AudioEffects.clamp(.highpass, 5000), 2000)
    }

    func testCrushStepsDecreaseWithAmount() {
        XCTAssertEqual(SignalDsp.crushSteps(amount: 0), 32768)
        XCTAssertEqual(SignalDsp.crushSteps(amount: 1), 8)
    }

    func testSaturationCurveBounds() {
        let curve = SignalDsp.saturationCurve(amount: 0.8)
        XCTAssertTrue(curve.allSatisfy { $0 >= -1.0001 && $0 <= 1.0001 })
        XCTAssertEqual(Double(curve.first ?? 0), -1, accuracy: 0.001)
        XCTAssertEqual(Double(curve.last ?? 0), 1, accuracy: 0.001)
    }

    // MARK: - LRU 修剪

    func testLRUEvictsOldestFirst() {
        let now = Date()
        let entries = [
            CacheEntryRecord(uid: "a", lastAccess: now.addingTimeInterval(-100), size: 100),
            CacheEntryRecord(uid: "b", lastAccess: now, size: 100),
        ]
        XCTAssertEqual(CacheEvictionPolicy.evictedUids(entries: entries, limitBytes: 150), ["a"])
    }

    func testLRUUnderLimitKeepsAll() {
        let now = Date()
        let entries = [
            CacheEntryRecord(uid: "a", lastAccess: now, size: 60),
            CacheEntryRecord(uid: "b", lastAccess: now, size: 60),
        ]
        XCTAssertTrue(CacheEvictionPolicy.evictedUids(entries: entries, limitBytes: 200).isEmpty)
    }

    func testLRUUnlimitedKeepsAll() {
        let now = Date()
        let entries = [CacheEntryRecord(uid: "a", lastAccess: now, size: 100)]
        XCTAssertTrue(CacheEvictionPolicy.evictedUids(entries: entries, limitBytes: 0).isEmpty)
    }

    func testLRUEvictsUntilUnderLimit() {
        let now = Date()
        let entries = [
            CacheEntryRecord(uid: "a", lastAccess: now.addingTimeInterval(-300), size: 80),
            CacheEntryRecord(uid: "b", lastAccess: now.addingTimeInterval(-200), size: 80),
            CacheEntryRecord(uid: "c", lastAccess: now, size: 80),
        ]
        XCTAssertEqual(CacheEvictionPolicy.evictedUids(entries: entries, limitBytes: 120), ["a", "b"])
    }

    // MARK: - 失败跳过策略

    func testNetworkRetriesThenStops() {
        let error = SourceError(.network, "net")
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 0, autoSkipUnplayable: false), .retry(after: 1.0))
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 1, autoSkipUnplayable: false), .retry(after: 3.0))
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 2, autoSkipUnplayable: false), .stop)
    }

    func testUnplayableSkipsOnlyWhenEnabled() {
        let error = SourceError(.vipRequired, "vip")
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 0, autoSkipUnplayable: true), .skipNext)
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 0, autoSkipUnplayable: false), .stop)
    }

    func testRegionAndCopyrightCountAsUnplayable() {
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: SourceError(.regionBlocked, "region"),
                                                      attempt: 0, autoSkipUnplayable: true), .skipNext)
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: SourceError(.copyrightBlocked, "cr"),
                                                      attempt: 0, autoSkipUnplayable: true), .skipNext)
    }

    func testAuthStopsRegardlessOfSkipSetting() {
        let error = SourceError(.authRequired, "auth")
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 0, autoSkipUnplayable: true), .stop)
    }

    func testInvalidResponseStopsWithoutRetry() {
        let error = SourceError(.invalidResponse, "bad")
        XCTAssertEqual(PlaybackFailurePolicy.decision(error: error, attempt: 0, autoSkipUnplayable: false), .stop)
    }
}
