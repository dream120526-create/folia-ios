import XCTest
@testable import Folia

final class StageDioramaTextMeasureTests: XCTestCase {
    func testMeasureEmptyIsZero() {
        XCTAssertEqual(dioramaMeasureTextWidth(""), 0, accuracy: 1e-6)
    }

    func testMeasureLatinWidthPositiveAndMonotonic() {
        let short = dioramaMeasureTextWidth("Hi")
        let long = dioramaMeasureTextWidth("Hello world")
        XCTAssertGreaterThan(short, 0)
        XCTAssertGreaterThan(long, short)
    }

    func testMeasureCjkWidthPositive() {
        let cjk = dioramaMeasureTextWidth("歌词测量")
        XCTAssertGreaterThan(cjk, 0)
    }

    func testPrefixWidthDoesNotExceedTotal() {
        let full = "Diorama 编队"
        let total = dioramaMeasureTextWidth(full)
        let prefix = dioramaMeasureTextWidth(String(full.prefix(3)))
        XCTAssertLessThanOrEqual(prefix, total + 1e-6)
    }

    func testActiveUnitsLayout() {
        let full = "Hello world"
        let units = ["Hello", "world"]
        let layout = dioramaMeasureActiveUnits(fullText: full, units: units)
        XCTAssertGreaterThan(layout.lineWidthPx, 0)
        XCTAssertEqual(layout.placed.count, 2)
        XCTAssertGreaterThanOrEqual(layout.placed[1].prefixPx, layout.placed[0].prefixPx)
    }
}
