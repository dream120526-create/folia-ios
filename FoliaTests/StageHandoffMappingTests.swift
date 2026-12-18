import XCTest
@testable import Folia

final class StageHandoffMappingTests: XCTestCase {
    func testProgressSinceStartDone() {
        XCTAssertEqual(stageProgressSince(value: 0.4, start: 1), 1)
        let mapped = stageProgressSince(value: 0.5, start: 0.25)
        XCTAssertEqual(mapped, 1 / 3, accuracy: 1e-6)
    }

    func testHandoffProgressBoundsAndMonotonic() {
        for crossover in [0.0, 0.25, 0.5, 0.75, 1.0] {
            var previous = 0.0
            for step in 0...20 {
                let value = Double(step) / 20
                let progress = mapStageTrackHandoffProgress(timeProgress: value, crossover: crossover)
                XCTAssertGreaterThanOrEqual(progress, 0)
                XCTAssertLessThanOrEqual(progress, 1)
                XCTAssertGreaterThanOrEqual(progress, previous - 1e-9)
                previous = progress
            }
        }
    }

    func testHandoffProgressAlignsCrossover() {
        // crossover 落在端点时退回线性；50% 对齐 crossover。
        let linear = mapStageTrackHandoffProgress(timeProgress: 0.5, crossover: 0)
        XCTAssertEqual(linear, 0.5, accuracy: 1e-6)

        let aligned = mapStageTrackHandoffProgress(timeProgress: 0.5, crossover: 0.5)
        XCTAssertEqual(aligned, 0.5, accuracy: 1e-6)
    }

    func testCommitGateDecisions() {
        // 同一首歌、词变了 → 提交。
        let commit = decideStageSongCommit(StageSongCommitInput(
            seed: "s1", committedSeed: "s1",
            lyricsSignature: "3|新词|1", committedSignature: "3|旧词|1",
            isCommittedInstrumental: false))
        XCTAssertEqual(commit, .commit(isInstrumental: false))

        // 同一首歌、词被清空（切歌间隙）→ 观察。
        let watch = decideStageSongCommit(StageSongCommitInput(
            seed: "s1", committedSeed: "s1",
            lyricsSignature: "", committedSignature: "3|旧词|1",
            isCommittedInstrumental: false))
        XCTAssertEqual(watch, .watch)

        // 新歌、词已到且不同 → 提交。
        let newSong = decideStageSongCommit(StageSongCommitInput(
            seed: "s2", committedSeed: "s1",
            lyricsSignature: "2|新词|2", committedSignature: "3|旧词|1",
            isCommittedInstrumental: false))
        XCTAssertEqual(newSong, .commit(isInstrumental: false))

        // 新歌、词还没到 → 观察。
        let pending = decideStageSongCommit(StageSongCommitInput(
            seed: "s2", committedSeed: "s1",
            lyricsSignature: "", committedSignature: "3|旧词|1",
            isCommittedInstrumental: false))
        XCTAssertEqual(pending, .watch)
    }

    func testInstrumentalConfirmation() {
        let playing = StageInstrumentalWatchState(sawPlaybackReset: true, playbackTime: 2.5, elapsedMs: 0)
        XCTAssertTrue(isStageInstrumentalConfirmed(playing))

        let loading = StageInstrumentalWatchState(sawPlaybackReset: false, playbackTime: 0, elapsedMs: 100)
        XCTAssertFalse(isStageInstrumentalConfirmed(loading))

        let grace = StageInstrumentalWatchState(sawPlaybackReset: false, playbackTime: 0, elapsedMs: 9000)
        XCTAssertTrue(isStageInstrumentalConfirmed(grace))
    }
}
