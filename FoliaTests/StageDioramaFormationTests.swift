import XCTest
import simd
@testable import Folia

final class StageDioramaFormationTests: XCTestCase {
    private func makeLines(_ count: Int) -> [LyricLine] {
        (0..<count).map { index in
            var line = LyricLine(words: [], startTime: 0, endTime: 1, fullText: "line \(index)")
            line.blockIndex = index / 4
            line.songPart = "verse"
            if index == 6 { line.isChorus = true }
            return line
        }
    }

    func testShotSelectionDeterministic() {
        let seed = "formation-seed"
        let lines = makeLines(12)
        let first = getDioramaShot(lineIndex: 3, lines: lines, seed: seed, subMode: "normal")
        let second = getDioramaShot(lineIndex: 3, lines: lines, seed: seed, subMode: "normal")
        XCTAssertEqual(first, second)
    }

    func testShotSelectionVariesAcrossLines() {
        let seed = "formation-seed"
        let lines = makeLines(12)
        var shots = Set<DioramaShot>()
        for index in 0..<10 {
            shots.insert(getDioramaShot(lineIndex: index, lines: lines, seed: seed, subMode: "normal"))
        }
        XCTAssertGreaterThan(shots.count, 1)
    }

    func testBuildFormationSpecsValid() {
        let allowed: Set<DioramaFormationKind> = [.box, .sphere, .cone, .torus]
        let lines = makeLines(12)
        for shot in DioramaShot.allCases {
            let specs = buildDioramaFormation(lineIndex: 1, lines: lines, seed: "s",
                                               shot: shot, volumeScale: 1)
            XCTAssertFalse(specs.isEmpty, "\(shot) 缺编队体素")
            for spec in specs {
                XCTAssertTrue(allowed.contains(spec.kind))
                XCTAssertGreaterThan(spec.scale, 0)
                XCTAssertGreaterThanOrEqual(spec.stretchY, 0)
            }
        }
    }

    func testPathFramesCountAndAdvance() {
        let frames = buildDioramaPath(count: 5, seed: "path-seed")
        XCTAssertEqual(frames.count, 5)
        for index in 1..<frames.count {
            let step = frames[index].position - frames[index - 1].position
            XCTAssertGreaterThan(simd_length(step), 0)
        }
    }

    func testTextPlacementBounded() {
        let placement = getDioramaTextPlacement(lineIndex: 4, seed: "text-seed", weaveScale: 1)
        XCTAssertLessThanOrEqual(abs(placement.offsetR), dioramaTextOffsetR * 2 + 0.01)
        XCTAssertLessThanOrEqual(abs(placement.offsetU), dioramaTextOffsetU * 2 + 0.01)
        XCTAssertLessThanOrEqual(abs(placement.roll), dioramaTextRoll * 2 + 0.01)
        XCTAssertLessThanOrEqual(abs(placement.yaw), dioramaTextYaw * 2 + 0.01)
    }
}
