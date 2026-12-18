import XCTest
@testable import Folia

// MARK: - 酷狗签名 / 设备标识单测（移植自 KuGouMusicApi v1.6.0 helper.js）

final class SourcesASignatureTests: XCTestCase {

    func testAndroidSignatureMatchesMd5Construction() {
        let params = ["a": "1", "b": "2"]
        let body = "{}"
        let sorted = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined()
        let expected = SourceCrypto.md5Hex("\(KugouCrypto.liteSalt)\(sorted)\(body)\(KugouCrypto.liteSalt)")
        XCTAssertEqual(KugouCrypto.androidSignature(params: params, body: body), expected)
    }

    func testWebSignatureMatchesMd5Construction() {
        let params = ["a": "1", "b": "2"]
        let sorted = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined()
        let expected = SourceCrypto.md5Hex("\(KugouCrypto.webSalt)\(sorted)\(KugouCrypto.webSalt)")
        XCTAssertEqual(KugouCrypto.webSignature(params: params), expected)
    }

    func testAnonymousSearchSignature() {
        let params = ["keyword": "晴天", "page": "1"]
        let sorted = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined()
        let expected = SourceCrypto.md5Hex("\(KugouCrypto.liteSalt)\(sorted)\(KugouCrypto.liteSalt)")
        XCTAssertEqual(
            KugouCrypto.anonymousSearchSignature(params: params, now: Date()), expected)
    }

    func testTrackKeyIsMd5() {
        let key = KugouCrypto.trackKey(hash: "HASH", mid: "mid1", userid: "0", appid: "3116")
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key, SourceCrypto.md5Hex("HASH185672dd44712f60bb1736df5a377e823116mid10"))
    }

    func testFreshMidAndDfidShape() {
        XCTAssertEqual(KugouCrypto.freshMid().count, 32)
        XCTAssertEqual(KugouCrypto.freshDfid().count, 24)
    }
}
