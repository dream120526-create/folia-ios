import XCTest
@testable import Folia

final class ModsZipTests: XCTestCase {
    func testStoredAndDeflateEntriesRoundTrip() throws {
        let hello = Data("folium".utf8)
        let note = Data(String(repeating: "模组内容 ", count: 200).utf8)
        let zip = ZipTestBuilder.makeZip(entries: [
            (name: "hello.txt", data: hello, method: 0),
            (name: "note.txt", data: note, method: 8)
        ])
        let entries = try ZipArchive.parse(data: zip)
        XCTAssertEqual(entries.count, 2)
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        XCTAssertEqual(byName["hello.txt"], hello)
        XCTAssertEqual(byName["note.txt"], note)
    }

    func testPathTraversalRejected() {
        let zip = ZipTestBuilder.makeZip(entries: [
            (name: "../evil.txt", data: Data("x".utf8), method: 0)
        ])
        XCTAssertThrowsError(try ZipArchive.parse(data: zip)) { error in
            guard case ZipArchiveError.pathTraversal(_) = error else { XCTFail(); return }
        }
    }

    func testAbsoluteEntryRejected() {
        XCTAssertThrowsError(try ZipArchive.safePath("/etc/passwd"))
        XCTAssertThrowsError(try ZipArchive.safePath("a/../../b"))
    }

    func testSafePathNormalizes() throws {
        let name = try ZipArchive.safePath("mod/./client.mjs")
        XCTAssertEqual(name, "mod/client.mjs")
    }
}
