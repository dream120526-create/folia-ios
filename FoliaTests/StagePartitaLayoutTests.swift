import XCTest
@testable import Folia

final class StagePartitaLayoutTests: XCTestCase {
    private func makeLine(_ text: String, start: Double) -> LyricLine {
        let words = text.split(separator: " ").map {
            LyricWord(text: String($0), startTime: start, endTime: start + 1)
        }
        return LyricLine(words: words, startTime: start, endTime: start + Double(words.count), fullText: text)
    }

    func testSequentialLayoutChunkCountAndDeterminism() {
        let line = makeLine("冬 雪 落 满 山 头 风 过 旧 楼", start: 10)
        let tuning = PartitaTuning.default
        let a = buildPartitaSequentialLayout(line: line, theme: .fallback, windowHeight: 800, tuning: tuning)
        let b = buildPartitaSequentialLayout(line: line, theme: .fallback, windowHeight: 800, tuning: tuning)
        XCTAssertEqual(a.columns, b.columns)
        let totalChunks = a.columns.reduce(0) { $0 + $1.words.count }
        XCTAssertGreaterThan(totalChunks, 0)
        XCTAssertLessThanOrEqual(totalChunks, line.words.count)
    }

    func testStaggerResolverOrdersAndClamps() {
        let swapped = PartitaTuningResolver.resolve([
            "staggerMin": .number(150), "staggerMax": .number(40),
        ])
        XCTAssertEqual(swapped.staggerMin, 40)
        XCTAssertEqual(swapped.staggerMax, 150)

        let clamped = PartitaTuningResolver.resolve([
            "staggerMin": .number(300), "staggerMax": .number(-20),
        ])
        XCTAssertEqual(clamped.staggerMin, 0)
        XCTAssertEqual(clamped.staggerMax, 180)
    }

    func testOverlapSpacingNonNegative() {
        let rows = [PartitaOverlapRow(
            widthsEm: [2, 1.5],
            wordConfigs: [
                PartitaWordConfig(id: "0", x: 0, y: 0, rotate: 0, scale: 1,
                                  marginBottomRem: 0.6, alignSelf: "center", passedRotate: 3),
                PartitaWordConfig(id: "1", x: 12, y: 0, rotate: 0, scale: 1,
                                  marginBottomRem: 0.6, alignSelf: "center", passedRotate: -3),
            ],
            config: PartitaWordConfig(id: "row", x: 0, y: 0, rotate: 0, scale: 1,
                                      marginBottomRem: 0.6, alignSelf: "center", passedRotate: 0),
            rtl: false)]
        let spacing = getPartitaOverlapSpacing(rows: rows)
        XCTAssertEqual(spacing.count, 1)
        XCTAssertGreaterThanOrEqual(spacing[0].marginBottomEm, 0)
        XCTAssertGreaterThanOrEqual(spacing[0].wordGapEm[0], 0)
    }

    func testGlowReachMonotonicWithScale() {
        let low = getGlowWordReach(width: 3, fontSize: 1,
                                   pose: PartitaGlowPose(scale: 1, rotate: 0, passedRotate: 0))
        let high = getGlowWordReach(width: 3, fontSize: 1,
                                     pose: PartitaGlowPose(scale: 1.6, rotate: 0, passedRotate: 0))
        XCTAssertGreaterThan(high.halfWidth, low.halfWidth)
    }
}
