import XCTest
@testable import Folia

@MainActor
final class UINavigationStateMachineTests: XCTestCase {

    func testSelectTab() {
        let nav = AppNavigationStore()
        nav.select(.search)
        XCTAssertEqual(nav.activeTab, .search)
    }

    func testPushPop() {
        let nav = AppNavigationStore()
        nav.push(.artist(ArtistRef(id: "a", name: "歌手")))
        XCTAssertEqual(nav.detailPath.count, 1)
        nav.pop()
        XCTAssertTrue(nav.detailPath.isEmpty)
    }

    func testPopToRoot() {
        let nav = AppNavigationStore()
        nav.push(.favorites)
        nav.push(.recent)
        nav.popToRoot()
        XCTAssertTrue(nav.detailPath.isEmpty)
    }

    func testPanelMutualExclusion() {
        let nav = AppNavigationStore()

        nav.togglePalette()
        XCTAssertTrue(nav.palettePresented)
        XCTAssertFalse(nav.settingsPresented)
        XCTAssertFalse(nav.queuePanelPresented)

        nav.presentSettings()
        XCTAssertTrue(nav.settingsPresented)
        XCTAssertFalse(nav.palettePresented)

        nav.toggleQueuePanel()
        XCTAssertTrue(nav.queuePanelPresented)
        XCTAssertFalse(nav.settingsPresented)
    }

    func testClosePlayerClearsQueue() {
        let nav = AppNavigationStore()
        nav.openPlayer()
        nav.toggleQueuePanel()
        XCTAssertTrue(nav.queuePanelPresented)
        nav.closePlayer()
        XCTAssertFalse(nav.playerPresented)
        XCTAssertFalse(nav.queuePanelPresented)
    }

    func testChromeToggle() {
        let nav = AppNavigationStore()
        nav.hideChrome()
        XCTAssertTrue(nav.chromeHidden)
        nav.revealChrome()
        XCTAssertFalse(nav.chromeHidden)
        nav.toggleChrome()
        XCTAssertTrue(nav.chromeHidden)
    }

    func testResetToRoot() {
        let nav = AppNavigationStore()
        nav.push(.favorites)
        nav.presentSettings()
        nav.togglePalette()
        nav.resetToRoot()
        XCTAssertTrue(nav.detailPath.isEmpty)
        XCTAssertFalse(nav.settingsPresented)
        XCTAssertFalse(nav.palettePresented)
        XCTAssertFalse(nav.chromeHidden)
    }
}
