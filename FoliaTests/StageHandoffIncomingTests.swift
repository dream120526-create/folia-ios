import XCTest
@testable import Folia

final class StageHandoffIncomingTests: XCTestCase {
    private func makeSong(source: String, id: String, title: String) -> Song {
        Song(source: source, id: id, title: title, artists: [])
    }

    func testIncomingHandoffMapped() {
        let current = makeSong(source: "a", id: "1", title: "当前")
        var incoming = makeSong(source: "b", id: "2", title: "下一首")
        incoming.coverUrl = "cover://next.jpg"
        let line = LyricLine(words: [LyricWord(text: "词", startTime: 0, endTime: 1)],
                             startTime: 0, endTime: 1, fullText: "词")
        let handoff = PlaybackHandoff(
            incomingSong: incoming, progress: 0.42,
            incomingLyrics: LyricData(lines: [line]),
            incomingTheme: .fallback, incomingCurrentTime: 0.5)

        guard let mapped = stageBuildIncomingHandoff(currentSeed: current.uid, handoff: handoff, theme: .fallback) else {
            XCTFail("expected incoming handoff")
            return
        }
        XCTAssertEqual(mapped.seed, incoming.uid)
        XCTAssertEqual(mapped.songTitle, "下一首")
        XCTAssertEqual(mapped.coverUrl, "cover://next.jpg")
        XCTAssertEqual(mapped.lines.count, 1)
        XCTAssertEqual(mapped.currentTime, 0.5, accuracy: 1e-6)
        XCTAssertEqual(mapped.currentLineIndex, 0)
        XCTAssertEqual(mapped.progress, 0.42, accuracy: 1e-6)
    }

    func testSameSongHandoffReturnsNil() {
        let song = makeSong(source: "a", id: "1", title: "单曲循环")
        let handoff = PlaybackHandoff(incomingSong: song, progress: 0.8)
        XCTAssertNil(stageBuildIncomingHandoff(currentSeed: song.uid, handoff: handoff, theme: .fallback))
    }

    func testProgressClamped() {
        let incoming = makeSong(source: "b", id: "2", title: "溢出进度")
        let handoff = PlaybackHandoff(incomingSong: incoming, progress: 1.7)
        guard let mapped = stageBuildIncomingHandoff(currentSeed: "a:1", handoff: handoff, theme: .fallback) else {
            XCTFail("expected incoming handoff")
            return
        }
        XCTAssertEqual(mapped.progress, 1, accuracy: 1e-6)
    }
}
