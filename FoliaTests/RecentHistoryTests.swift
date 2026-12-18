import XCTest
@testable import Folia

@MainActor
final class RecentHistoryTests: XCTestCase {

    private func makeHistory() -> RecentPlayHistory {
        let suite = "folia.test.recent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return RecentPlayHistory(defaults: defaults)
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "folia.test.recent.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

    private func song(_ id: String) -> Song {
        Song(source: "test", id: id, title: "曲 \(id)",
             artists: [ArtistRef(id: "a", name: "歌手")], durationMs: 200_000)
    }

    func testRecordDedupeMovesToFront() {
        let history = makeHistory()
        history.record(song("1"))
        history.record(song("2"))
        history.record(song("1"))
        XCTAssertEqual(history.songs.map(\.id), ["1", "2"])
    }

    func testRecordCapsAt200() {
        let history = makeHistory()
        for i in 0..<205 {
            history.record(song("\(i)"))
        }
        XCTAssertEqual(history.songs.count, 200)
        XCTAssertEqual(history.songs.first?.id, "204")
        XCTAssertEqual(history.songs.last?.id, "5")
    }

    func testPersistsAcrossInstances() {
        let defaults = makeDefaults()
        let first = RecentPlayHistory(defaults: defaults)
        first.record(song("1"))
        first.record(song("2"))

        let second = RecentPlayHistory(defaults: defaults)
        XCTAssertEqual(second.songs.map(\.id), ["2", "1"])
    }

    func testRemoveAndClear() {
        let history = makeHistory()
        history.record(song("1"))
        history.record(song("2"))
        history.remove(song("1"))
        XCTAssertEqual(history.songs.map(\.id), ["2"])
        history.clear()
        XCTAssertTrue(history.songs.isEmpty)
    }
}
