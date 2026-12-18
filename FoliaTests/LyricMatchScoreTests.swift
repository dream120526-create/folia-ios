import XCTest
@testable import Folia

final class LyricMatchScoreTests: XCTestCase {

    func testExactMatchAccepted() {
        let target = LyricMatchTarget(title: "Lemon", artist: "米津玄師", album: "Lemon", durationMs: 260_000)
        let candidate = LyricMatchCandidate(title: "Lemon", artist: "米津玄師", album: "Lemon", durationMs: 261_000)
        let result = LyricMatchScorer.score(target: target, candidate: candidate)
        XCTAssertTrue(result.titleMatched)
        XCTAssertTrue(result.artistMatched)
        XCTAssertEqual(result.durationMatched, true)
        XCTAssertTrue(result.accepted)
        XCTAssertGreaterThanOrEqual(result.score, 75)
    }

    func testDurationWithinThreeSecondsStillMatched() {
        let target = LyricMatchTarget(title: "晴天", artist: "周杰伦", durationMs: 269_000)
        let candidate = LyricMatchCandidate(title: "晴天", artist: "周杰伦", durationMs: 271_000)
        let result = LyricMatchScorer.score(target: target, candidate: candidate)
        XCTAssertEqual(result.durationMatched, true)
        XCTAssertTrue(result.accepted)
    }

    func testDifferentTitleRejected() {
        let target = LyricMatchTarget(title: "Lemon", artist: "米津玄師", durationMs: 260_000)
        let candidate = LyricMatchCandidate(title: "Melon", artist: "米津玄師", durationMs: 260_000)
        let result = LyricMatchScorer.score(target: target, candidate: candidate)
        XCTAssertFalse(result.titleMatched)
        XCTAssertFalse(result.accepted)
    }

    func testDifferentArtistRejected() {
        let target = LyricMatchTarget(title: "Lemon", artist: "米津玄師", durationMs: 260_000)
        let candidate = LyricMatchCandidate(title: "Lemon", artist: "其他歌手", durationMs: 260_000)
        let result = LyricMatchScorer.score(target: target, candidate: candidate)
        XCTAssertFalse(result.artistMatched)
        XCTAssertFalse(result.accepted)
    }

    func testTitlePunctuationNormalized() {
        let target = LyricMatchTarget(title: "Lemon (TV Size)", artist: "Artist", durationMs: 90_000)
        let candidate = LyricMatchCandidate(title: "Lemon", artist: "Artist", durationMs: 90_000)
        let result = LyricMatchScorer.score(target: target, candidate: candidate)
        XCTAssertGreaterThan(result.titleSimilarity, 0.65)
    }
}
