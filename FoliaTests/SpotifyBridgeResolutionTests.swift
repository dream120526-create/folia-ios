import XCTest

// MARK: - librespot 桥 JSON 契约纯逻辑测试
//
// 对齐 native/librespot-bridge 的 C ABI：
//   成功：{"url":"<cdn-url>","key":"<32-hex-aes-key>","size":<bytes>}
//   失败：{"error":"<message>"}
// 本测试不链接原生静态库，离线可跑；只校验宿主侧解析约定。

/// 成功 resolve 载荷（与桥接返回 JSON 一一对应）
struct SpotifyResolvedTrack: Equatable {
    let url: String
    let keyHex: String
    let size: Int
}

enum SpotifyBridgeContract {
    static func parseSuccess(_ object: [String: Any]) -> SpotifyResolvedTrack? {
        guard let url = object["url"] as? String, !url.isEmpty,
              let keyHex = object["key"] as? String,
              let size = (object["size"] as? NSNumber)?.intValue else {
            return nil
        }
        return SpotifyResolvedTrack(url: url, keyHex: keyHex, size: size)
    }

    static func parseError(_ object: [String: Any]) -> String? {
        object["error"] as? String
    }

    /// AES-128 密钥经 hex 编码后固定为 32 个字符。
    static func isValidKeyHex(_ keyHex: String) -> Bool {
        guard keyHex.count == 32 else { return false }
        return keyHex.unicodeScalars.allSatisfy { $0.properties.isHexDigit }
    }
}

final class SpotifyBridgeResolutionTests: XCTestCase {

    func testSuccessPayloadParsed() throws {
        let json = """
        {"url":"https://audio-example.spotifycdn.com/audio/abc?verify=1750","key":"\(String(repeating: "a", count: 32))","size":123456}
        """
        let data = Data(json.utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        let resolved = try XCTUnwrap(SpotifyBridgeContract.parseSuccess(object))
        XCTAssertEqual(resolved.url, "https://audio-example.spotifycdn.com/audio/abc?verify=1750")
        XCTAssertEqual(resolved.size, 123456)
        XCTAssertTrue(SpotifyBridgeContract.isValidKeyHex(resolved.keyHex))
        XCTAssertEqual(resolved.keyHex.count, 32)
    }

    func testErrorPayloadDetected() throws {
        let json = """
        {"error":"session closed, reconnect once"}
        """
        let data = Data(json.utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertNil(SpotifyBridgeContract.parseSuccess(object))
        XCTAssertEqual(SpotifyBridgeContract.parseError(object), "session closed, reconnect once")
    }

    func testRejectsMalformedKey() throws {
        let json = """
        {"url":"https://example.invalid/x","key":"short-key","size":100}
        """
        let data = Data(json.utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        let resolved = try XCTUnwrap(SpotifyBridgeContract.parseSuccess(object))
        XCTAssertFalse(SpotifyBridgeContract.isValidKeyHex(resolved.keyHex))
    }

    func testQualityMapping() {
        // 与 C ABI 约定一致：0 = 160 kbps，1 = 320 kbps。
        XCTAssertEqual(SpotifyBridgeQuality.low.bitrateKbps, 160)
        XCTAssertEqual(SpotifyBridgeQuality.high.bitrateKbps, 320)
    }
}

/// 质量档位（对齐 folia_sp_resolve 的 quality 参数）
enum SpotifyBridgeQuality: Int {
    case low = 0
    case high = 1

    var bitrateKbps: Int {
        switch self {
        case .low: 160
        case .high: 320
        }
    }
}
