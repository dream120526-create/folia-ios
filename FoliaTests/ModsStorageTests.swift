import XCTest
@testable import Folia

final class ModsStorageTests: XCTestCase {
    private func makeStore() -> ModStorageStore {
        ModStorageStore(modId: "storage-test-\(UUID().uuidString)", sourceExempt: false)
    }

    func testSetGetHasDeleteKeys() throws {
        let store = makeStore()
        XCTAssertFalse(store.has("k"))
        try store.set("k", .string("value"))
        XCTAssertTrue(store.has("k"))
        XCTAssertEqual(store.get("k"), .string("value"))
        XCTAssertEqual(store.keys(), ["k"])
        store.delete("k")
        XCTAssertFalse(store.has("k"))
    }

    func testStandardStorageLimitExceeded() throws {
        let store = makeStore()
        let huge = String(repeating: "a", count: 1_200_000)
        XCTAssertThrowsError(try store.set("big", .string(huge))) { error in
            guard case ModStorageError.limitExceeded(_) = error else { XCTFail(); return }
        }
    }

    func testSourceStorageRaisesLimit() {
        let standard = ModStorageStore(modId: "s1", sourceExempt: false)
        let source = ModStorageStore(modId: "s2", sourceExempt: true)
        XCTAssertEqual(standard.maxBytes, 1_048_576)
        XCTAssertEqual(source.maxBytes, 16_777_216)
    }
}
