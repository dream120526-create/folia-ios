import XCTest
import CoreGraphics
@testable import Folia

final class StageLucideIconTests: XCTestCase {
    func testUnknownNameFallsBackToStar() {
        let star = StageLucideResolver.resolve(name: "star")
        let unknown = StageLucideResolver.resolve(name: "no-such-icon")
        XCTAssertEqual(unknown.paths, star.paths)
    }

    func testAllRegisteredIconsProduceNonEmptyPath() {
        let names = ["star", "flower", "heart", "moon", "sun", "music", "sparkles",
                     "cloud-rain", "umbrella", "smile", "leaf", "store"]
        for name in names {
            let icon = StageLucideResolver.resolve(name: name)
            let path = StageLucideResolver.cgPath(icon, in: CGRect(x: 0, y: 0, width: 24, height: 24))
            XCTAssertFalse(path.isEmpty, "\(name) 路径为空")
        }
    }

    func testCircleElementsPreserved() {
        let flower = StageLucideResolver.resolve(name: "flower")
        XCTAssertFalse(flower.circles.isEmpty)
        let music = StageLucideResolver.resolve(name: "music")
        XCTAssertEqual(music.circles.count, 2)
    }

    func testPathScalesToRect() {
        let star = StageLucideResolver.resolve(name: nil)
        let small = StageLucideResolver.cgPath(star, in: CGRect(x: 0, y: 0, width: 10, height: 10))
        let large = StageLucideResolver.cgPath(star, in: CGRect(x: 0, y: 0, width: 40, height: 40))
        var smallBounds = CGRect.zero
        var largeBounds = CGRect.zero
        small.getBoundingRect(&smallBounds)
        large.getBoundingRect(&largeBounds)
        XCTAssertGreaterThan(largeBounds.width, smallBounds.width)
    }
}
