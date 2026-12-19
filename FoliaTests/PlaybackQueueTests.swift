import XCTest
@testable import Folia

final class PlaybackQueueTests: XCTestCase {

    private func song(_ id: String) -> Song {
        Song(source: "test", id: id, title: "曲 \(id)",
             artists: [ArtistRef(id: "a", name: "歌手")], durationMs: 200_000)
    }

    // MARK: - 队列变更

    func testAppendAndCurrentIndex() {
        let q = PlaybackQueue(songs: [song("1"), song("2")])
        q.append([song("3")])
        XCTAssertEqual(q.count, 3)
        XCTAssertEqual(q.currentIndex, 0)
    }

    func testInsertNextInsertsAfterCurrent() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 0)
        q.insertNext([song("X")])
        XCTAssertEqual(q.songs.map(\.id), ["1", "X", "2", "3"])
    }

    func testRemoveBeforeCurrentShiftsIndex() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 2)
        q.remove(at: 0)
        XCTAssertEqual(q.currentIndex, 1)
        XCTAssertEqual(q.songs.map(\.id), ["2", "3"])
    }

    func testMoveReorders() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 0)
        q.move(from: 2, to: 0)
        XCTAssertEqual(q.songs.map(\.id), ["3", "1", "2"])
        XCTAssertEqual(q.currentIndex, 1)
    }

    func testClearEmptiesQueue() {
        let q = PlaybackQueue(songs: [song("1"), song("2")])
        q.clear()
        XCTAssertTrue(q.isEmpty)
        XCTAssertEqual(q.currentIndex, -1)
    }

    func testJumpValidIndex() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")])
        q.jump(to: 2)
        XCTAssertEqual(q.currentIndex, 2)
    }

    // MARK: - 循环语义

    func testRepeatOffNextStopsAtEnd() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 2)
        XCTAssertNil(q.nextIndex())
    }

    func testRepeatOffAdvancesWithinQueue() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 0, repeatMode: .off)
        XCTAssertEqual(q.nextIndex(), 1)
    }

    func testRepeatAllWrapsAround() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 2, repeatMode: .all)
        XCTAssertEqual(q.nextIndex(), 0)
    }

    func testRepeatOneStaysCurrent() {
        let q = PlaybackQueue(songs: [song("1"), song("2")], startAt: 1, repeatMode: .one)
        XCTAssertEqual(q.nextIndex(), 1)
    }

    func testPreviousWithinQueue() {
        let q = PlaybackQueue(songs: [song("1"), song("2"), song("3")], startAt: 2)
        XCTAssertEqual(q.previousIndex(), 1)
    }

    func testPreviousOffStaysAtFirst() {
        let q = PlaybackQueue(songs: [song("1"), song("2")], startAt: 0, repeatMode: .off)
        XCTAssertEqual(q.previousIndex(), 0)
    }

    func testPreviousAllWrapsToEnd() {
        let q = PlaybackQueue(songs: [song("1"), song("2")], startAt: 0, repeatMode: .all)
        XCTAssertEqual(q.previousIndex(), 1)
    }

    // MARK: - Shuffle

    func testShuffleDoesNotRepeatCurrent() {
        let q = PlaybackQueue(
            songs: [song("1"), song("2"), song("3")],
            startAt: 0,
            shuffleEnabled: true,
            randomIndex: { $0 - 1 }
        )
        let next = q.nextIndex()
        XCTAssertNotEqual(next, 0)
        XCTAssertTrue((1...2).contains(next ?? -1))
    }

    func testShuffleWithSingleCandidatePicksOther() {
        let q = PlaybackQueue(
            songs: [song("1"), song("2")],
            startAt: 0,
            shuffleEnabled: true,
            randomIndex: { $0 - 1 }
        )
        XCTAssertEqual(q.nextIndex(), 1)
    }
}
