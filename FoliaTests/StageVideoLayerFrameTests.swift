import XCTest
@testable import Folia

final class StageVideoLayerFrameTests: XCTestCase {
    private let view = CGSize(width: 1000, height: 600)

    func testAspectFillScaleMatches() {
        let same = StageVideoLayerGeometry.aspectFillScale(
            video: CGSize(width: 1600, height: 960), view: view)
        XCTAssertEqual(same, 0.625, accuracy: 1e-6)

        let wideVideo = StageVideoLayerGeometry.aspectFillScale(
            video: CGSize(width: 1000, height: 1000), view: view)
        // 视口更宽 → 按宽度铺满，高度超出（不出现上下大黑边）。
        XCTAssertEqual(wideVideo, 1.0, accuracy: 1e-6)

        let tallVideo = StageVideoLayerGeometry.aspectFillScale(
            video: CGSize(width: 500, height: 1000), view: view)
        // 视口更宽 → 按宽度铺满，高度超出（不出现上下大黑边）。
        XCTAssertEqual(tallVideo, 2.0, accuracy: 1e-6)
    }

    func testBaseTransformIdentityCentered() {
        let frame = VideoLayerFrame(centerX: 0, centerY: 0, scale: 1, rotation: 0)
        let transform = StageVideoLayerGeometry.baseTransform(
            frame: frame, video: CGSize(width: 1600, height: 960), view: view)
        // 视图层 frame=bounds、anchorPoint 默认 0.5，layer 位置即视口中心；identity 偏移为 0，
        // 变换平移只携带 frame.centerX/Y 的相对偏移，不重复加视口半宽/半高。
        XCTAssertEqual(transform.tx, 0, accuracy: 1e-6)
        XCTAssertEqual(transform.ty, 0, accuracy: 1e-6)
        XCTAssertEqual(transform.a, 0.625, accuracy: 1e-6)
        XCTAssertEqual(transform.d, 0.625, accuracy: 1e-6)
    }

    func testPanNormalizationRoundTrip() {
        let frame = VideoLayerFrame(centerX: 0, centerY: 0, scale: 1, rotation: 0)
        let panned = StageVideoLayerGeometry.applyPan(
            previous: frame, translationPx: CGPoint(x: 100, y: -60), view: view)
        XCTAssertEqual(panned.centerX, 100 / (view.width / 2), accuracy: 1e-6)
        XCTAssertEqual(panned.centerY, -60 / (view.height / 2), accuracy: 1e-6)

        let center = StageVideoLayerGeometry.centerPixels(
            centerX: panned.centerX, centerY: panned.centerY, view: view)
        XCTAssertEqual(center.x, 100, accuracy: 1e-6)
        XCTAssertEqual(center.y, -60, accuracy: 1e-6)
    }

    func testPinchClampsMinimum() {
        let frame = VideoLayerFrame(centerX: 0, centerY: 0, scale: 1, rotation: 0)
        let pinched = StageVideoLayerGeometry.applyPinch(previous: frame, factor: 0.01)
        XCTAssertEqual(pinched.scale, 0.2, accuracy: 1e-6)
    }

    func testRotationAccumulates() {
        let frame = VideoLayerFrame(centerX: 0, centerY: 0, scale: 1, rotation: 0)
        let rotated = StageVideoLayerGeometry.applyRotation(previous: frame, deltaRadians: .pi / 2)
        XCTAssertEqual(rotated.rotation, .pi / 2, accuracy: 1e-6)
    }
}
