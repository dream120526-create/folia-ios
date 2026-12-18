import XCTest
@testable import Folia

@MainActor
final class UISettingsBindingTests: XCTestCase {

    func testBoolRoundTrip() {
        let store = SettingsStore.shared
        store.set(AppSettings.showTranslation, false)
        XCTAssertFalse(store.value(AppSettings.showTranslation))
        store.set(AppSettings.showTranslation, true)
        XCTAssertTrue(store.value(AppSettings.showTranslation))
    }

    func testIntRoundTrip() {
        let store = SettingsStore.shared
        store.set(AppSettings.sleepTimerMinutes, 30)
        XCTAssertEqual(store.value(AppSettings.sleepTimerMinutes), 30)
    }

    func testDoubleRoundTrip() {
        let store = SettingsStore.shared
        store.set(AppSettings.crossfadeSec, 4.5)
        XCTAssertEqual(store.value(AppSettings.crossfadeSec), 4.5, accuracy: 0.001)
    }

    func testStringRoundTrip() {
        let store = SettingsStore.shared
        store.set(AppSettings.aiThemeEndpoint, "https://example.test/api")
        XCTAssertEqual(store.value(AppSettings.aiThemeEndpoint), "https://example.test/api")
    }

    func testBindingGetSet() {
        let store = SettingsStore.shared
        let binding = store.binding(AppSettings.reduceMotion)
        binding.wrappedValue = true
        XCTAssertTrue(store.value(AppSettings.reduceMotion))
    }

    func testResetRestoresDefault() {
        let store = SettingsStore.shared
        store.set(AppSettings.daylightTheme, true)
        store.reset(AppSettings.daylightTheme)
        XCTAssertFalse(store.value(AppSettings.daylightTheme))
    }
}
