import XCTest
@testable import Folia

/// 会话失效判定 / 错误码映射单测：401/11012/invalid_grant → authRequired，其余按契约分类。
final class SourcesBSessionTests: XCTestCase {

    // MARK: 网易云

    func testNeteaseCheckResponseAuthCodes() {
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": 301])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .authRequired)
        }
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": -401])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .authRequired)
        }
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": -460])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .authRequired)
        }
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": 512])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .regionBlocked)
        }
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": 408])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .network)
        }
        XCTAssertThrowsError(try NeteaseAPI.checkResponse(["code": 500])) { error in
            XCTAssertEqual((error as? SourceError)?.code, .network)
        }
        XCTAssertNoThrow(try NeteaseAPI.checkResponse(["code": 200]))
        XCTAssertNoThrow(try NeteaseAPI.checkResponse([:]))
    }

    func testNeteaseHTTPErrorMapping() {
        XCTAssertEqual(NeteaseAPI.mapHTTPError(HTTPError.badStatus(401, Data())).code, .authRequired)
        XCTAssertEqual(NeteaseAPI.mapHTTPError(HTTPError.badStatus(403, Data())).code, .notAvailable)
        XCTAssertEqual(NeteaseAPI.mapHTTPError(HTTPError.badStatus(429, Data())).code, .rateLimited)
        XCTAssertEqual(NeteaseAPI.mapHTTPError(HTTPError.badStatus(503, Data())).code, .network)
        XCTAssertEqual(NeteaseAPI.mapHTTPError(HTTPError.invalidURL("x")).code, .invalidResponse)
    }

    // MARK: 波点

    func testBodianUpstreamCodeMapping() {
        XCTAssertEqual(BodianAPI.mapUpstreamCode(11012, message: "").code, .authRequired)
        XCTAssertEqual(BodianAPI.mapUpstreamCode(407, message: "").code, .regionBlocked)
        XCTAssertEqual(BodianAPI.mapUpstreamCode(20018, message: "").code, .notAvailable)
        XCTAssertEqual(BodianAPI.mapUpstreamCode(999, message: "").code, .invalidResponse)
    }

    func testBodianHTTPErrorMapping() {
        XCTAssertEqual(BodianAPI.mapHTTPError(HTTPError.badStatus(401, Data())).code, .authRequired)
        XCTAssertEqual(BodianAPI.mapHTTPError(HTTPError.badStatus(403, Data())).code, .notAvailable)
        XCTAssertEqual(BodianAPI.mapHTTPError(HTTPError.badStatus(429, Data())).code, .rateLimited)
        XCTAssertEqual(BodianAPI.mapHTTPError(HTTPError.badStatus(502, Data())).code, .network)
    }

    // MARK: YTM

    func testYTMHTTPErrorMapping() {
        XCTAssertEqual(YTMClient.mapHTTPError(HTTPError.badStatus(401, Data())).code, .authRequired)
        XCTAssertEqual(YTMClient.mapHTTPError(HTTPError.badStatus(403, Data())).code, .notAvailable)
        XCTAssertEqual(YTMClient.mapHTTPError(HTTPError.badStatus(429, Data())).code, .rateLimited)
        XCTAssertEqual(YTMClient.mapHTTPError(HTTPError.badStatus(504, Data())).code, .network)
    }

    // MARK: Spotify

    func testSpotifyHTTPErrorMapping() {
        XCTAssertEqual(SpotifyClient.mapHTTPError(HTTPError.badStatus(401, Data()), operation: "test").code, .authRequired)
        XCTAssertEqual(SpotifyClient.mapHTTPError(HTTPError.badStatus(403, Data()), operation: "test").code, .notAvailable)
        XCTAssertEqual(SpotifyClient.mapHTTPError(HTTPError.badStatus(404, Data()), operation: "test").code, .notAvailable)
        XCTAssertEqual(SpotifyClient.mapHTTPError(HTTPError.badStatus(429, Data()), operation: "test").code, .rateLimited)
        XCTAssertEqual(SpotifyClient.mapHTTPError(HTTPError.badStatus(500, Data()), operation: "test").code, .network)
    }

    func testSpotifySessionExpiry() {
        let expired = SpotifySession(accessToken: "a", refreshToken: "r",
                                     expiresAt: Date().addingTimeInterval(-10),
                                     account: nil, premium: nil, planKnown: false)
        XCTAssertTrue(expired.isExpiring)
        let fresh = SpotifySession(accessToken: "a", refreshToken: "r",
                                   expiresAt: Date().addingTimeInterval(3_600),
                                   account: nil, premium: true, planKnown: true)
        XCTAssertFalse(fresh.isExpiring)
    }

    func testSpotifyPlanSemantics() {
        // 只有本次运行亲口答过免费（premium == false && planKnown）才拒播；读失败沿用已存值。
        let unknown = SpotifySession(accessToken: "a", refreshToken: "r", expiresAt: Date(),
                                     account: nil, premium: nil, planKnown: false)
        XCTAssertNil(unknown.premium)
        let free = SpotifySession(accessToken: "a", refreshToken: "r", expiresAt: Date(),
                                  account: nil, premium: false, planKnown: true)
        XCTAssertEqual(free.premium, false)
        let paid = SpotifySession(accessToken: "a", refreshToken: "r", expiresAt: Date(),
                                  account: nil, premium: true, planKnown: true)
        XCTAssertEqual(paid.premium, true)
    }

    // MARK: Apple Music

    func testAppleMusicHTTPErrorMapping() {
        XCTAssertEqual(AppleMusicAPI.mapHTTPError(HTTPError.badStatus(401, Data())).code, .authRequired)
        XCTAssertEqual(AppleMusicAPI.mapHTTPError(HTTPError.badStatus(403, Data())).code, .regionBlocked)
        XCTAssertEqual(AppleMusicAPI.mapHTTPError(HTTPError.badStatus(429, Data())).code, .rateLimited)
        XCTAssertEqual(AppleMusicAPI.mapHTTPError(HTTPError.badStatus(500, Data())).code, .network)
    }

    func testAppleMusicSessionChannelReadiness() {
        let ready = AppleMusicSession(developerToken: "dt", musicUserToken: "mt", storefront: "us", account: nil)
        XCTAssertTrue(ready.webChannelReady)
        let missing = AppleMusicSession(developerToken: "", musicUserToken: "mt", storefront: "us", account: nil)
        XCTAssertFalse(missing.webChannelReady)
    }
}
