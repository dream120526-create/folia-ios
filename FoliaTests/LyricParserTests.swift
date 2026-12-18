import XCTest
@testable import Folia

final class LyricParserTests: XCTestCase {

    // MARK: 普通 LRC（行同步）

    func testPlainLRCParse() throws {
        let raw = """
        [ti:测试曲]
        [ar:测试歌手]
        [00:01.00] 第一行歌词
        [00:03.50] 第二行歌词
        """
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 2)
        XCTAssertEqual(data.title, "测试曲")
        XCTAssertEqual(data.artist, "测试歌手")
        let first = data.lines[0]
        XCTAssertEqual(first.startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(first.fullText, "第一行歌词")
        XCTAssertFalse(data.isWordByWord ?? true)
        XCTAssertEqual(data.lines[1].startTime, 3.5, accuracy: 0.001)
    }

    // MARK: 增强 LRC（逐字时间戳）

    func testEnhancedLRCParse() throws {
        let raw = "[00:00.00]<00:00.50>爱<00:01.00>你"
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 1)
        let line = data.lines[0]
        XCTAssertTrue(data.isWordByWord ?? false)
        XCTAssertEqual(line.words.count, 2)
        XCTAssertEqual(line.words[0].text, "爱")
        XCTAssertEqual(line.words[0].startTime, 0.5, accuracy: 0.001)
        XCTAssertEqual(line.words[1].text, "你")
        XCTAssertEqual(line.words[1].startTime, 1.0, accuracy: 0.001)
    }

    // MARK: KRC（酷狗，字标签相对行首，毫秒）

    func testKRCParse() throws {
        let raw = "[1000,2000]<0,500,0>我<500,500,0>爱<1000,1000,0>你"
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 1)
        let line = data.lines[0]
        XCTAssertEqual(line.startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(line.words.count, 3)
        XCTAssertEqual(line.words[0].text, "我")
        XCTAssertEqual(line.words[0].startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(line.words[0].endTime, 1.5, accuracy: 0.001)
        XCTAssertEqual(line.words[1].text, "爱")
        XCTAssertEqual(line.words[1].startTime, 1.5, accuracy: 0.001)
        XCTAssertEqual(line.words[2].text, "你")
        XCTAssertEqual(line.words[2].startTime, 2.0, accuracy: 0.001)
    }

    // MARK: QRC（QQ，圆括号绝对毫秒标签）

    func testQRCParse() throws {
        let raw = "[1000,2000](1000,500,0)我(1500,500,0)你"
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 1)
        let line = data.lines[0]
        XCTAssertEqual(line.words.count, 2)
        XCTAssertEqual(line.words[0].text, "我")
        XCTAssertEqual(line.words[0].startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(line.words[0].endTime, 1.5, accuracy: 0.001)
        XCTAssertEqual(line.words[1].text, "你")
        XCTAssertEqual(line.words[1].startTime, 1.5, accuracy: 0.001)
    }

    // MARK: AWLRC（酷狗/LX，行头毫秒分数，字标签相对行首）

    func testAwlrcParse() throws {
        let raw = "[00:01.500]<0,500>我<500,500>爱"
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 1)
        let line = data.lines[0]
        XCTAssertTrue(data.isWordByWord ?? false)
        XCTAssertEqual(line.startTime, 1.5, accuracy: 0.001)
        XCTAssertEqual(line.words.count, 2)
        XCTAssertEqual(line.words[0].text, "我")
        XCTAssertEqual(line.words[0].startTime, 1.5, accuracy: 0.001)
        XCTAssertEqual(line.words[0].endTime, 2.0, accuracy: 0.001)
        XCTAssertEqual(line.words[1].text, "爱")
        XCTAssertEqual(line.words[1].startTime, 2.0, accuracy: 0.001)
    }

    // MARK: TTML（agent / 背景人声 / songPart / 翻译）

    func testTTMLParse() throws {
        let raw = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">
          <body>
            <div>
              <p begin="00:01.000" end="00:03.000" itunes:songPart="chorus">
                <span begin="00:01.000" end="00:01.500">我</span>
                <span begin="00:01.500" end="00:02.000">爱</span>
                <span role="translation" begin="00:01.000" end="00:01.500">me</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let data = try XCTUnwrap(LyricTextParser().parse(raw))
        XCTAssertEqual(data.lines.count, 1)
        let line = data.lines[0]
        XCTAssertEqual(line.startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(line.words.count, 2)
        XCTAssertEqual(line.words[0].text, "我")
        XCTAssertEqual(line.translation, "me")
        XCTAssertEqual(line.songPart, "chorus")
        XCTAssertEqual(line.isChorus, true)
    }

    // MARK: 分词

    func testAutoSegmentation() throws {
        let line = LyricLine(words: [LyricWord(text: "我爱你", startTime: 0, endTime: 1)],
                             startTime: 0, endTime: 1, fullText: "我爱你")
        let segments = LyricSegmentation.segments(for: line)
        XCTAssertFalse(segments.isEmpty)
        XCTAssertEqual(segments.joined(), "我爱你")
    }

    // MARK: 行定位（lineIndex）

    func testLineIndex() throws {
        let lines = [
            LyricLine(words: [], startTime: 0, endTime: 2, fullText: "a"),
            LyricLine(words: [], startTime: 2, endTime: 4, fullText: "b"),
        ]
        let data = LyricData(lines: lines)
        XCTAssertEqual(data.lineIndex(at: -1), -1)
        XCTAssertEqual(data.lineIndex(at: 0), 0)
        XCTAssertEqual(data.lineIndex(at: 2.5), 1)
    }
}
