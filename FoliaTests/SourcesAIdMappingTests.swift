import XCTest
@testable import Folia

// MARK: - 音源 id 口径映射单测：kugou=大写 hash；qq=songmid（publicId=数字 songid）

final class SourcesAIdMappingTests: XCTestCase {

    // MARK: 酷狗

    func testKugouHashIsUppercaseAndLyricId() {
        let raw: [String: Any] = [
            "FileHash": "abcdef1234567890abcdef1234567890",
            "SongName": "告白气球",
            "AlbumName": "周杰伦的床边故事",
            "Singers": [["name": "周杰伦"]],
        ]
        let song = KugouModels.mapSong(raw)
        XCTAssertEqual(song?.source, "kugou")
        XCTAssertEqual(song?.id, "ABCDEF1234567890ABCDEF1234567890")
        XCTAssertEqual(song?.lyricIds?["kugou"], "ABCDEF1234567890ABCDEF1234567890")
        XCTAssertEqual(song?.data?["hash"]?.stringValue, "ABCDEF1234567890ABCDEF1234567890")
    }

    // MARK: QQ

    func testQqSongMidAndNumericPublicId() {
        let raw: [String: Any] = [
            "mid": "003iRvX2Qx4abc",
            "songid": "1023456789",
            "title": "起风了",
            "durationMs": 260_000,
            "singer": [["mid": "singer-mid-1", "name": "买辣椒也用券"]],
            "album": ["name": "起风了", "mid": "album-mid-1"],
        ]
        let song = QQModels.mapSong(raw)
        XCTAssertEqual(song?.source, "qq")
        // song.id = songmid；publicId = 数字 songid。
        XCTAssertEqual(song?.id, "003iRvX2Qx4abc")
        XCTAssertEqual(song?.publicId, "1023456789")
        XCTAssertEqual(song?.lyricIds?["qq"], "003iRvX2Qx4abc")
        XCTAssertEqual(song?.data?["songId"]?.stringValue, "1023456789")
        XCTAssertEqual(song?.data?["songMid"]?.stringValue, "003iRvX2Qx4abc")

        // 回查辅助方法。
        XCTAssertEqual(QQModels.songMid(of: song!), "003iRvX2Qx4abc")
        XCTAssertEqual(QQModels.numericSongId(of: song!), 1023456789)
    }

    func testQqNumericOnlySongHasEmptyMid() {
        let raw: [String: Any] = [
            "songid": "987654321",
            "title": "无 mid 曲目",
        ]
        let song = QQModels.mapSong(raw)
        XCTAssertNotNil(song)
        XCTAssertEqual(QQModels.numericSongId(of: song!), 987654321)
        XCTAssertTrue(QQModels.songMid(of: song!).isEmpty || QQModels.songMid(of: song!) == song!.id)
    }

    func testQqPlaylistSummaryMapping() {
        let raw: [String: Any] = [
            "tid": "7234567890", "dirName": "我的收藏", "songNum": 42,
        ]
        let summary = QQModels.mapPlaylistSummary(raw)
        XCTAssertEqual(summary?.source, "qq")
        XCTAssertEqual(summary?.id, "7234567890")
        XCTAssertEqual(summary?.name, "我的收藏")
        XCTAssertEqual(summary?.trackCount, 42)
    }
}
