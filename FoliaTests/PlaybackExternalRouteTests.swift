import XCTest
@testable import Folia

@MainActor
final class PlaybackExternalRouteTests: XCTestCase {

    private final class FakeDriver: ExternalPlaybackDriving {
        var status: ExternalPlaybackStatus?
        func play(song: Song, startSec: Double) async throws {}
        func pause() async {}
        func resume() async {}
        func seek(to seconds: Double) async {}
        func setVolume(_ volume: Float) async {}
        func status() async -> ExternalPlaybackStatus? { status }
        func stop() async {}
    }

    @MainActor
    private final class FakeSource: AudioSource {
        let id: String
        let displayName: String
        let markGlyph: String = "·"
        let markColorHex: String = "#FFFFFF"
        let capabilities: SourceCapabilities = []
        let availability: SourceAvailability = .ready
        private let ext: ExternalPlaybackDriving?
        init(id: String, external: ExternalPlaybackDriving?) {
            self.id = id
            self.displayName = id
            self.ext = external
        }
        var externalPlayback: ExternalPlaybackDriving? { ext }
    }

    private func makeSong() -> Song {
        Song(source: "appleMusic", id: "123", title: "曲",
             artists: [ArtistRef(id: "a", name: "歌手")], durationMs: 200_000)
    }

    // MARK: - 路线选择

    func testDriverNilForNilSource() {
        XCTAssertNil(PlaybackExternalRoute.driver(for: nil))
    }

    func testDriverExtractedFromSource() {
        let driver = FakeDriver()
        let source = FakeSource(id: "appleMusic", external: driver)
        XCTAssertTrue(PlaybackExternalRoute.driver(for: source) === driver)
    }

    func testNilDriverForPlainSource() {
        let source = FakeSource(id: "local", external: nil)
        XCTAssertNil(PlaybackExternalRoute.driver(for: source))
    }

    // MARK: - 归属校验

    func testMatchesByIdOrUid() {
        let song = makeSong()
        XCTAssertTrue(PlaybackExternalRoute.matches(
            status: ExternalPlaybackStatus(songId: "123", isPlaying: true), song: song))
        XCTAssertTrue(PlaybackExternalRoute.matches(
            status: ExternalPlaybackStatus(songId: "appleMusic:123", isPlaying: true), song: song))
        XCTAssertFalse(PlaybackExternalRoute.matches(
            status: ExternalPlaybackStatus(songId: "other", isPlaying: true), song: song))
    }

    func testMatchesNilSongIdPasses() {
        let song = makeSong()
        XCTAssertTrue(PlaybackExternalRoute.matches(status: ExternalPlaybackStatus(isPlaying: true), song: song))
        XCTAssertTrue(PlaybackExternalRoute.matches(status: nil, song: song))
    }

    // MARK: - 状态映射

    func testSnapshotFieldsMapping() {
        let song = makeSong()
        let status = ExternalPlaybackStatus(songId: "123", isPlaying: true, positionSec: 40, durationSec: 200)
        let fields = PlaybackExternalRoute.snapshotFields(
            status: status, song: song, fallbackPosition: 0, fallbackDuration: 0)
        XCTAssertEqual(fields.isPlaying, true)
        XCTAssertEqual(fields.positionSec, 40)
        XCTAssertEqual(fields.durationSec, 200)
    }

    func testSnapshotFieldsClampsPositionAndFallbackDuration() {
        let song = makeSong()
        let status = ExternalPlaybackStatus(songId: "123", isPlaying: false, positionSec: 999, durationSec: 0)
        let fields = PlaybackExternalRoute.snapshotFields(
            status: status, song: song, fallbackPosition: 5, fallbackDuration: 180)
        XCTAssertEqual(fields.durationSec, 180)
        XCTAssertEqual(fields.positionSec, 180)
    }

    func testSnapshotFieldsMismatchReturnsFallback() {
        let song = makeSong()
        let status = ExternalPlaybackStatus(songId: "nope", isPlaying: true, positionSec: 10, durationSec: 60)
        let fields = PlaybackExternalRoute.snapshotFields(
            status: status, song: song, fallbackPosition: 3, fallbackDuration: 90)
        XCTAssertEqual(fields.positionSec, 3)
        XCTAssertEqual(fields.durationSec, 90)
        XCTAssertFalse(fields.isPlaying)
    }

    // MARK: - 曲末判定

    func testIsEndedWhenStoppedAtTail() {
        let status = ExternalPlaybackStatus(isPlaying: false, positionSec: 199.8, durationSec: 200)
        XCTAssertTrue(PlaybackExternalRoute.isEnded(status: status, duration: 200))
    }

    func testIsNotEndedWhilePlaying() {
        let status = ExternalPlaybackStatus(isPlaying: true, positionSec: 199.8, durationSec: 200)
        XCTAssertFalse(PlaybackExternalRoute.isEnded(status: status, duration: 200))
    }

    func testIsNotEndedWithZeroDuration() {
        let status = ExternalPlaybackStatus(isPlaying: false, positionSec: 10, durationSec: 0)
        XCTAssertFalse(PlaybackExternalRoute.isEnded(status: status, duration: 0))
    }
}
