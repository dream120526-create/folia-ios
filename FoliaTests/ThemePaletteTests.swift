import XCTest
@testable import Folia
import UIKit

final class ThemePaletteTests: XCTestCase {
    private func solidImage(_ color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32))
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
    }

    func testExtractDominantColor() throws {
        let image = solidImage(.red)
        let colors = ColorPalette.extract(from: image)
        XCTAssertFalse(colors.isEmpty)
        guard let dominant = colors.first else { XCTFail(); return }
        XCTAssertGreaterThan(dominant.r, dominant.g)
        XCTAssertGreaterThan(dominant.r, dominant.bBlue)
    }

    func testThemeBuilderFallbackAndPalette() {
        let empty = ColorPalette.theme(from: [], name: "兜底")
        XCTAssertFalse(empty.light.backgroundColor.isEmpty)
        XCTAssertFalse(empty.dark.backgroundColor.isEmpty)

        let red = LabColor(l: 0.5, a: 0.3, b: 0.1, r: 0.9, g: 0.1, bBlue: 0.1, population: 1)
        let dual = ColorPalette.theme(from: [red], name: "红色")
        XCTAssertEqual(dual.dark.accentColor, dual.light.accentColor)
    }

    func testDefaultThemeFallback() {
        let theme = Theme.fallback
        XCTAssertFalse(theme.backgroundColor.isEmpty)
        XCTAssertFalse(theme.primaryColor.isEmpty)
    }
}
