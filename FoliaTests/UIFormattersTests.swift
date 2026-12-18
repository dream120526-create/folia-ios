import XCTest
@testable import Folia

final class UIFormattersTests: XCTestCase {

    func testDurationNilAndZero() {
        XCTAssertEqual(FoliaFormatters.duration(nil), "--:--")
        XCTAssertEqual(FoliaFormatters.duration(0), "0:00")
    }

    func testDurationMinutes() {
        XCTAssertEqual(FoliaFormatters.duration(75), "1:15")
        XCTAssertEqual(FoliaFormatters.duration(59), "0:59")
    }

    func testDurationHours() {
        XCTAssertEqual(FoliaFormatters.duration(3661), "1:01:01")
        XCTAssertEqual(FoliaFormatters.duration(3600), "1:00:00")
    }

    func testDurationMs() {
        XCTAssertEqual(FoliaFormatters.durationMs(nil), "")
        XCTAssertEqual(FoliaFormatters.durationMs(0), "")
        XCTAssertEqual(FoliaFormatters.durationMs(200_000), "3:20")
    }

    func testRateLabel() {
        XCTAssertEqual(FoliaFormatters.rateLabel(1), "1.00x")
        XCTAssertEqual(FoliaFormatters.rateLabel(0.5), "0.50x")
        XCTAssertEqual(FoliaFormatters.rateLabel(2), "2.00x")
        XCTAssertEqual(FoliaFormatters.rateLabel(99), "2.00x")
    }

    func testVolumeLabel() {
        XCTAssertEqual(FoliaFormatters.volumeLabel(0), "0%")
        XCTAssertEqual(FoliaFormatters.volumeLabel(0.5), "50%")
        XCTAssertEqual(FoliaFormatters.volumeLabel(1), "100%")
        XCTAssertEqual(FoliaFormatters.volumeLabel(-0.2), "0%")
    }

    func testSongSubtitle() {
        let song = Song(source: "local", id: "1", title: "曲",
                        artists: [ArtistRef(id: "a", name: "歌手")],
                        album: AlbumRef(id: "al", name: "专辑"))
        XCTAssertEqual(FoliaFormatters.songSubtitle(song), "歌手 · 专辑")

        let bare = Song(source: "local", id: "2", title: "曲", artists: [])
        XCTAssertEqual(FoliaFormatters.songSubtitle(bare), "未知歌手")
    }

    func testTrackCount() {
        XCTAssertEqual(FoliaFormatters.trackCount(nil), "0 首")
        XCTAssertEqual(FoliaFormatters.trackCount(0), "0 首")
        XCTAssertEqual(FoliaFormatters.trackCount(12), "12 首")
    }

    func testRepeatLabel() {
        XCTAssertEqual(FoliaFormatters.repeatLabel(.off), "关闭循环")
        XCTAssertEqual(FoliaFormatters.repeatLabel(.all), "列表循环")
        XCTAssertEqual(FoliaFormatters.repeatLabel(.one), "单曲循环")
    }
}
