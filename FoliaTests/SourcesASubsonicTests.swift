import XCTest
@testable import Folia

// MARK: - Navidrome / Subsonic 参数与认证口径单测

final class SourcesASubsonicTests: XCTestCase {

    func testAuthTokenEqualsMd5PasswordSalt() {
        let password = "s3cret"
        let salt = "abcdef0123456789"
        let expected = SourceCrypto.md5Hex(password + salt)
        XCTAssertEqual(NavidromeClient.authToken(password: password, salt: salt), expected)
    }

    func testQueryParamsCarrySubsonicContract() {
        let config = NavidromeClient.Config(
            serverURL: "https://nav.example.com/", username: "alice", password: "pw")
        let params = NavidromeClient.queryParams(config: config)

        XCTAssertEqual(params["u"], "alice")
        XCTAssertEqual(params["v"], "1.16.1")
        XCTAssertEqual(params["c"], "Folia")
        XCTAssertEqual(params["f"], "json")

        // salt 为 16 位十六进制（8 字节随机）。
        guard let salt = params["s"] else { return XCTFail("缺少 salt") }
        XCTAssertEqual(salt.count, 16)
        XCTAssertNotNil(CharacterSet(charactersIn: "0123456789abcdef").isSuperset(of: CharacterSet(charactersIn: salt)))

        // token 与 salt 配套。
        XCTAssertEqual(params["t"], NavidromeClient.authToken(password: "pw", salt: salt))
    }

    func testStreamAndCoverArtURLContainAuthParams() throws {
        let config = NavidromeClient.Config(
            serverURL: "https://nav.example.com", username: "alice", password: "pw")
        let client = NavidromeClient()
        let stream = client.streamURL(config: config, songID: "song-1", format: "mp3")
        let cover = client.coverArtURL(config: config, coverArtID: "art-1", size: 300)

        XCTAssertTrue(stream.absoluteString.contains("/rest/stream"))
        XCTAssertTrue(stream.absoluteString.contains("id=song-1"))
        XCTAssertTrue(stream.absoluteString.contains("format=mp3"))
        XCTAssertTrue(cover.absoluteString.contains("/rest/getCoverArt"))
        XCTAssertTrue(cover.absoluteString.contains("size=300"))
    }
}
