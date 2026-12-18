import XCTest
@testable import Folia

@MainActor
final class LyricServiceTests: XCTestCase {

    func testOffsetClock() {
        let svc = LyricService.shared
        svc.offsetSec = 2
        XCTAssertEqual(svc.lyricTime(playbackTime: 10), 12, accuracy: 0.001)
        svc.offsetSec = -1
        XCTAssertEqual(svc.lyricTime(playbackTime: 10), 9, accuracy: 0.001)
        svc.offsetSec = 0
    }

    func testManualLyricsAssignment() {
        let svc = LyricService.shared
        let song = Song(source: "local", id: "test-manual", title: "t", artists: [])
        let line = LyricLine(words: [], startTime: 0, endTime: 1, fullText: "手动歌词")
        svc.setManualLyrics(LyricData(lines: [line]), for: song)
        XCTAssertEqual(svc.lyric.lines.first?.fullText, "手动歌词")
        XCTAssertEqual(svc.lyric.providerSource, "manual")
        XCTAssertEqual(svc.lyric.providerSongId, "test-manual")
    }

    func testLoadedLinesAnnotatedWithSegments() {
        let svc = LyricService.shared
        let song = Song(source: "local", id: "test-annotate", title: "t", artists: [])
        let line = LyricLine(words: [LyricWord(text: "我爱你", startTime: 0, endTime: 1)],
                             startTime: 0, endTime: 1, fullText: "我爱你")
        svc.setManualLyrics(LyricData(lines: [line]), for: song)
        let annotated = svc.lyric.lines.first
        XCTAssertNotNil(annotated?.autoWordSegments)
        XCTAssertFalse(annotated?.autoWordSegments?.isEmpty ?? true)
    }
}
