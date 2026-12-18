import XCTest
@testable import Folia

final class SyncCodingTests: XCTestCase {
    func testSettingsRecordRoundTrip() throws {
        let record = SyncedSettingsRecord(
            schemaVersion: 1,
            updatedAt: "2026-12-18T10:00:00Z",
            data: [
                "visualizerMode": .string("classic"),
                "lyricsFontScale": .number(1.25),
                "showSubtitleTranslation": .bool(true)
            ])
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(SyncedSettingsRecord.self, from: data)
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded.data["lyricsFontScale"], .number(1.25))
    }

    func testThemeRecordRoundTrip() throws {
        let light = Theme(
            name: "晨光",
            backgroundColor: "#F2EFE9",
            primaryColor: "#1C1C22",
            accentColor: "#7A6FD6",
            secondaryColor: "#55555E")
        let dark = Theme(
            name: "子夜",
            backgroundColor: "#0B0B10",
            primaryColor: "#FFFFFF",
            accentColor: "#8B7CF6",
            secondaryColor: "#A0A0B8")
        let dual = SyncedDualTheme(light: light, dark: dark)
        let record = SyncedThemeRecord(
            fingerprint: "local:123",
            theme: dual,
            updatedAt: "2026-12-18T10:00:00Z",
            source: "auto")
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(SyncedThemeRecord.self, from: data)
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded.theme.dark.name, "子夜")
        XCTAssertEqual(decoded.theme.light.name, "晨光")
    }

    func testRemoteStateDecoding() throws {
        let json = """
        {
            "schemaVersion": 1,
            "settingsUpdatedAt": "2026-12-18T09:00:00Z",
            "themesUpdatedAt": null,
            "themeCount": 3
        }
        """
        let state = try JSONDecoder().decode(SyncRemoteState.self, from: Data(json.utf8))
        XCTAssertEqual(state.schemaVersion, 1)
        XCTAssertEqual(state.themeCount, 3)
        XCTAssertNil(state.themesUpdatedAt)
    }
}
