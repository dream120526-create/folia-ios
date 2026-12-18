import XCTest
@testable import Folia

final class CoreModelTests: XCTestCase {
    func testLyricLineIndexBinarySearch() {
        let lines = [
            LyricLine(words: [], startTime: 0, endTime: 2, fullText: "a"),
            LyricLine(words: [], startTime: 2, endTime: 4, fullText: "b"),
            LyricLine(words: [], startTime: 5, endTime: 8, fullText: "c"),
        ]
        let data = LyricData(lines: lines)
        XCTAssertEqual(data.lineIndex(at: -1), -1)
        XCTAssertEqual(data.lineIndex(at: 0), 0)
        XCTAssertEqual(data.lineIndex(at: 3.9), 1)
        XCTAssertEqual(data.lineIndex(at: 4.5), 1)
        XCTAssertEqual(data.lineIndex(at: 5), 2)
        XCTAssertEqual(data.lineIndex(at: 100), 2)
    }

    func testSongCodableRoundTrip() throws {
        var song = Song(source: "kugou", id: "ABC", title: "测试", artists: [ArtistRef(id: "1", name: "歌手")],
                        album: AlbumRef(id: "a", name: "专辑"), durationMs: 200_000,
                        lyricIds: ["qq": "mid001"], data: ["k": .number(3)])
        song.publicId = "123"
        let data = try JSONEncoder().encode(song)
        let back = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(back, song)
        XCTAssertEqual(back.uid, "kugou:ABC")
        XCTAssertEqual(back.durationSec, 200)
    }

    func testJSONValueRoundTrip() throws {
        let v: JSONValue = .object(["a": .array([.number(1), .string("x"), .bool(true), .null])])
        let data = try JSONEncoder().encode(v)
        let back = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(v, back)
    }

    func testCSSColorParsing() {
        // 不崩即为通过基础校验（颜色分量在 UI 快照测试中验证）
        _ = Color(css: "#8B7CF6")
        _ = Color(css: "#fff")
        _ = Color(css: "rgb(10, 20, 30)")
        _ = Color(css: "rgba(10, 20, 30, 0.5)")
        _ = Color(css: "nonsense")
    }
}

import SwiftUI