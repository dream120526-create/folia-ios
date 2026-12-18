import XCTest
@testable import Folia

final class ModsManifestTests: XCTestCase {
    func testValidClientManifest() throws {
        let json = """
        {
            "folium": 2,
            "id": "sample-aurora",
            "name": "Aurora",
            "version": "1.0.0",
            "author": "dev",
            "description": "demo",
            "client": "client.mjs",
            "permissions": ["net.fetch"],
            "locales": "locales",
            "sources": [ { "id": "local", "requires": [] } ]
        }
        """
        let parsed = try ModManifestValidator.validate(data: Data(json.utf8))
        XCTAssertEqual(parsed.manifest.id, "sample-aurora")
        XCTAssertEqual(parsed.manifest.folium, 2)
        XCTAssertEqual(parsed.manifest.client, "client.mjs")
        XCTAssertEqual(parsed.manifest.permissions, ["net.fetch"])
        XCTAssertEqual(parsed.localesFolder, "locales")
        XCTAssertEqual(parsed.manifest.sources?.first?.id, "local")
    }

    func testMissingIdThrows() {
        let json = """
        { "name": "x", "version": "1.0.0" }
        """
        XCTAssertThrowsError(try ModManifestValidator.validate(data: Data(json.utf8))) { error in
            XCTAssertTrue(error is ModManifestError)
        }
    }

    func testInvalidIdThrows() {
        let json = """
        { "id": "bad id!", "name": "x", "version": "1.0.0" }
        """
        XCTAssertThrowsError(try ModManifestValidator.validate(data: Data(json.utf8))) { error in
            guard case .invalidId = error as? ModManifestError else { XCTFail(); return }
        }
    }

    func testPathTraversalEntryRejected() {
        let json = """
        { "id": "mod", "name": "x", "version": "1.0.0", "client": "../escape.mjs" }
        """
        XCTAssertThrowsError(try ModManifestValidator.validate(data: Data(json.utf8))) { error in
            guard case .invalidEntry = error as? ModManifestError else { XCTFail(); return }
        }
    }

    func testUnknownPermissionRejected() {
        let json = """
        { "id": "mod", "name": "x", "version": "1.0.0", "permissions": ["rm -rf"] }
        """
        XCTAssertThrowsError(try ModManifestValidator.validate(data: Data(json.utf8))) { error in
            guard case .invalidPermission = error as? ModManifestError else { XCTFail(); return }
        }
    }

    func testFoliumDefaultAndWarnings() throws {
        let json = """
        { "id": "mod", "name": "x", "version": "1.0.0", "client": "index.mjs" }
        """
        let parsed = try ModManifestValidator.validate(data: Data(json.utf8))
        XCTAssertNil(parsed.manifest.folium)
        XCTAssertFalse(parsed.warnings.isEmpty)
    }
}
