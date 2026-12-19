import XCTest
@testable import Folia

// MARK: - 网络误报修复回归测试
// Bug：网络正常却提示「网络较弱，加载可能较慢」。
// 根因：所有 HTTP 5xx / 4xx 非鉴权 / WKWebView JS 异常 / 取消请求都被塞进 .network 或 .rateLimited，
//      HomeViewModel.message(for:) 无差别映射成 weakNetwork。
// 这里按「底层取消 → 分类 → 文案 → 多源聚合」逐层锁死行为。

@MainActor
final class NetworkErrorClassificationTests: XCTestCase {

    // MARK: SourceError.transport 分型

    func testConnectivityURLErrorsAreMarkedConnectivityFailure() {
        let cases: [URLError.Code] = [
            .notConnectedToInternet, .networkConnectionLost,
            .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
        ]
        for code in cases {
            let mapped = SourceError.transport(URLError(code), message: "请求失败")
            XCTAssertEqual(mapped.code, .network, "\(code) 应归为 network")
            XCTAssertTrue(mapped.isConnectivityFailure, "\(code) 应标记为真实连通性失败")
            XCTAssertEqual(HomeViewModel.message(for: mapped), FoliaStrings.weakNetwork)
        }

        // 超时单独提示：服务端卡住也会超时，不能武断显示「网络较弱」。
        let timedOut = SourceError.transport(URLError(.timedOut), message: "请求超时")
        XCTAssertEqual(timedOut.code, .network)
        XCTAssertFalse(timedOut.isConnectivityFailure)
        XCTAssertEqual(HomeViewModel.message(for: timedOut), FoliaStrings.requestTimeout)
        XCTAssertNotEqual(HomeViewModel.message(for: timedOut), FoliaStrings.weakNetwork)
    }

    func testCancelledAndNonConnectivityErrorsAreNotWeakNetwork() {
        let cancelled = SourceError.transport(URLError(.cancelled), message: "cancelled")
        XCTAssertEqual(cancelled.code, .unknown)
        XCTAssertFalse(cancelled.isConnectivityFailure)

        let cancellation = SourceError.transport(CancellationError(), message: "cancelled")
        XCTAssertEqual(cancellation.code, .unknown)
        XCTAssertFalse(cancellation.isConnectivityFailure)

        // WKError / NSError 之类非 URLError 一律不冒充网络差
        let webScriptError = NSError(domain: "WKErrorDomain", code: 4,
                                     userInfo: [NSLocalizedDescriptionKey: "A JavaScript exception occurred"])
        let mappedWeb = SourceError.transport(webScriptError, message: "Apple Music 网页通道请求失败: A JavaScript exception occurred")
        XCTAssertFalse(mappedWeb.isConnectivityFailure)
        XCTAssertNotEqual(mappedWeb.code, .network)
        XCTAssertNotEqual(HomeViewModel.message(for: mappedWeb), FoliaStrings.weakNetwork)
        // 已带来源的中文脚本错误直接展示原因，不再被吞成笼统的「服务暂时不可用」。
        XCTAssertEqual(HomeViewModel.message(for: mappedWeb), mappedWeb.message)
        XCTAssertTrue(HomeViewModel.message(for: mappedWeb).contains("网页通道"))

        // 未列入连通性的 URLError（如 badServerResponse）也不能当弱网
        let badServer = SourceError.transport(URLError(.badServerResponse), message: "bad response")
        XCTAssertFalse(badServer.isConnectivityFailure)
        XCTAssertEqual(badServer.code, .unknown)
        XCTAssertNotEqual(HomeViewModel.message(for: badServer), FoliaStrings.weakNetwork)
    }

    // MARK: HTTP 状态码映射

    func testServer5xxIsServerUnavailableNotWeakNetwork() {
        let mapped = SourceHTTPError.make(HTTPError.badStatus(503, Data()), operation: "歌单")
        XCTAssertEqual(mapped.code, .network)
        XCTAssertEqual(mapped.httpStatus, 503)
        XCTAssertFalse(mapped.isConnectivityFailure)
        let message = HomeViewModel.message(for: mapped)
        XCTAssertEqual(message, FoliaStrings.serverUnavailable)
        XCTAssertNotEqual(message, FoliaStrings.weakNetwork)
    }

    func testClient4xxIsInvalidResponseNotNetwork() {
        for status in [400, 405, 409, 422] {
            let mapped = SourceHTTPError.make(HTTPError.badStatus(status, Data()), operation: "搜索")
            XCTAssertEqual(mapped.code, .invalidResponse, "HTTP \(status) 应为 invalidResponse")
            XCTAssertFalse(mapped.isConnectivityFailure)
            let message = HomeViewModel.message(for: mapped)
            XCTAssertNotEqual(message, FoliaStrings.weakNetwork)
            XCTAssertTrue(message.contains("\(status)"))
        }
    }

    func testHTTPAuthAndRateLimitMappings() {
        let unauthorized = SourceHTTPError.make(HTTPError.badStatus(401, Data()), operation: "搜索")
        XCTAssertEqual(unauthorized.code, .authRequired)
        // 有具体错误详情时直接展示详情（「搜索: 登录态已失效」），而不是吞成笼统的「登录已过期」。
        XCTAssertEqual(HomeViewModel.message(for: unauthorized), unauthorized.message)
        XCTAssertTrue(HomeViewModel.message(for: unauthorized).contains("登录态已失效"))
        XCTAssertNotEqual(HomeViewModel.message(for: unauthorized), FoliaStrings.weakNetwork)
        // 只有空详情的鉴权失败才回落到通用登录过期文案。
        XCTAssertEqual(HomeViewModel.message(for: SourceError(.authRequired, "")), FoliaStrings.loginExpired)

        let forbidden = SourceHTTPError.make(HTTPError.badStatus(403, Data()), operation: "搜索")
        XCTAssertEqual(forbidden.code, .notAvailable)

        let rateLimited = SourceHTTPError.make(HTTPError.badStatus(429, Data()), operation: "搜索")
        XCTAssertEqual(rateLimited.code, .rateLimited)
        XCTAssertEqual(HomeViewModel.message(for: rateLimited), FoliaStrings.tooManyRequests)
        XCTAssertNotEqual(HomeViewModel.message(for: rateLimited), FoliaStrings.weakNetwork)

        let notFound = SourceHTTPError.make(HTTPError.badStatus(404, Data()), operation: "搜索")
        XCTAssertEqual(notFound.code, .notAvailable)
    }

    func testSourceHTTPTransportClassifiesUnderlyingCause() {
        let timedOut = SourceHTTPError.make(HTTPError.transport(URLError(.timedOut)), operation: "加载")
        XCTAssertEqual(timedOut.code, .network)
        XCTAssertFalse(timedOut.isConnectivityFailure)
        XCTAssertEqual(HomeViewModel.message(for: timedOut), FoliaStrings.requestTimeout)

        let cancelled = SourceHTTPError.make(CancellationError(), operation: "加载")
        XCTAssertEqual(cancelled.code, .unknown)
        XCTAssertEqual(HomeViewModel.message(for: cancelled), FoliaStrings.requestCancelled)

        let cancelledURL = SourceHTTPError.make(HTTPError.transport(URLError(.cancelled)), operation: "加载")
        XCTAssertFalse(cancelledURL.isConnectivityFailure)
        XCTAssertEqual(HomeViewModel.message(for: cancelledURL), FoliaStrings.requestCancelled)
    }

    func testAppleMusicMapper5xxNotWeakNetwork() {
        let server = AppleMusicAPI.mapHTTPError(HTTPError.badStatus(500, Data()))
        XCTAssertEqual(server.code, .network)
        XCTAssertEqual(server.httpStatus, 500)
        XCTAssertFalse(server.isConnectivityFailure)
        XCTAssertEqual(HomeViewModel.message(for: server), FoliaStrings.serverUnavailable)
        XCTAssertNotEqual(HomeViewModel.message(for: server), FoliaStrings.weakNetwork)

        let rate = AppleMusicAPI.mapHTTPError(HTTPError.badStatus(429, Data()))
        XCTAssertEqual(HomeViewModel.message(for: rate), FoliaStrings.tooManyRequests)

        let jsError = AppleMusicAPI.mapHTTPError(HTTPError.transport(
            NSError(domain: "WKErrorDomain", code: 4, userInfo: nil)))
        XCTAssertEqual(HomeViewModel.message(for: jsError), FoliaStrings.serverUnavailable)

        let cancelled = AppleMusicAPI.mapHTTPError(CancellationError())
        XCTAssertEqual(HomeViewModel.message(for: cancelled), FoliaStrings.requestCancelled)
    }

    func testSpotifyBridgeBusinessFailureNotNetwork() {
        let message = "Spotify 播放失败: premium required"
        let mapped = SpotifyAudioResolver.classifyBridgeError(message)
        XCTAssertEqual(mapped.code, .notAvailable)
        XCTAssertNotEqual(HomeViewModel.message(for: mapped), FoliaStrings.weakNetwork)

        let unknown = SpotifyAudioResolver.classifyBridgeError("internal bridge error")
        XCTAssertEqual(unknown.code, .unknown)
        XCTAssertNotEqual(HomeViewModel.message(for: unknown), FoliaStrings.weakNetwork)
    }

    // MARK: 文案映射

    func testMessageMappingPerErrorKind() {
        XCTAssertEqual(HomeViewModel.message(for: CancellationError()), FoliaStrings.requestCancelled)
        XCTAssertEqual(HomeViewModel.message(for: URLError(.timedOut)), FoliaStrings.requestTimeout)
        XCTAssertEqual(HomeViewModel.message(for: URLError(.cancelled)), FoliaStrings.requestCancelled)

        let loginRequired = SourceError(.authRequired, "尚未登录账号")
        XCTAssertEqual(HomeViewModel.message(for: loginRequired), FoliaStrings.loginRequired)

        let invalid = SourceError(.invalidResponse, "搜索: 请求失败（HTTP 422）", httpStatus: 422)
        XCTAssertEqual(HomeViewModel.message(for: invalid), "搜索: 请求失败（HTTP 422）")

        let rate = SourceError(.rateLimited, "操作过于频繁")
        XCTAssertEqual(HomeViewModel.message(for: rate), FoliaStrings.tooManyRequests)

        let captcha = SourceError(.rateLimited, "触发风控，需要验证码")
        XCTAssertEqual(HomeViewModel.message(for: captcha), "触发风控，需要验证码")

        // 旧式未带 flag 的 5xx 仍按 detail 识别为服务不可用，而不是弱网
        let legacy5xx = SourceError(.network, "Apple Music 服务暂不可用", httpStatus: 503)
        XCTAssertEqual(HomeViewModel.message(for: legacy5xx), FoliaStrings.serverUnavailable)

        let legacyTimeout = SourceError(.network, "请求超时")
        XCTAssertEqual(HomeViewModel.message(for: legacyTimeout), FoliaStrings.requestTimeout)

        let notAvailable = SourceError(.notAvailable, "版权限制")
        XCTAssertEqual(HomeViewModel.message(for: notAvailable), "版权限制")

        XCTAssertEqual(HomeViewModel.message(for: SourceError(.unknown, "Apple Music 网页通道请求失败: boom")),
                       "Apple Music 网页通道请求失败: boom")
        // 纯英文底层系统错误仍回落通用服务不可用，避免把 WKErrorDomain 原文直接丢给用户。
        XCTAssertEqual(HomeViewModel.message(for: SourceError(.unknown, "The operation couldn't be completed.")),
                       FoliaStrings.serverUnavailable)
        XCTAssertEqual(HomeViewModel.message(for: SourceError(.unknown, "请求已取消。")),
                       FoliaStrings.requestCancelled)
    }

    // MARK: 多源错误聚合

    func testAggregateSkipsCancellation() {
        XCTAssertNil(HomeViewModel.aggregateMessage(for: []))
        XCTAssertNil(HomeViewModel.aggregateMessage(for: [CancellationError(), URLError(.cancelled)]))
    }

    func testAggregatePriorityAuthOverConnectivity() {
        let auth = SourceError(.authRequired, "登录态已失效")
        let connectivity = SourceError(.network, "连接丢失", isConnectivityFailure: true)
        XCTAssertEqual(HomeViewModel.aggregateMessage(for: [connectivity, auth]),
                       HomeViewModel.message(for: auth))
    }

    func testAggregatePriorityConnectivityOverServer() {
        let connectivity = SourceError(.network, "连接丢失", isConnectivityFailure: true)
        let server = SourceError(.network, "服务暂时不可用", httpStatus: 503)
        XCTAssertEqual(HomeViewModel.aggregateMessage(for: [server, connectivity]), FoliaStrings.weakNetwork)
    }

    func testAggregateServerThenRateLimit() {
        let server = SourceError(.network, "服务暂时不可用", httpStatus: 502)
        let rate = SourceError(.rateLimited, "too many requests", httpStatus: 429)
        XCTAssertEqual(HomeViewModel.aggregateMessage(for: [rate, server]), FoliaStrings.serverUnavailable)
        XCTAssertEqual(HomeViewModel.aggregateMessage(for: [rate]), FoliaStrings.tooManyRequests)
    }

    // MARK: 首页自动重试判定

    func testTransientAggregateOnlyRetriesTemporaryFailures() {
        let server = SourceError(.network, "服务暂不可用", httpStatus: 503)
        let timeout = SourceError(.network, "请求超时，请稍后重试。", httpStatus: 408)
        let parseZero = SourceError(.invalidResponse, "Apple Music 网页通道失败: not-ready", httpStatus: 0)
        let parse502 = SourceError(.invalidResponse, "HTTP 502", httpStatus: 502)
        let unknown = SourceError(.unknown, "The operation couldn't be completed.")
        XCTAssertTrue(HomeViewModel.isTransientAggregate([server, timeout]))
        XCTAssertTrue(HomeViewModel.isTransientAggregate([parseZero]))
        XCTAssertTrue(HomeViewModel.isTransientAggregate([parse502, unknown]))

        let auth = SourceError(.authRequired, "登录态已失效", httpStatus: 401)
        let region = SourceError(.regionBlocked, "该地区不可用", httpStatus: 403)
        let notConfigured = SourceError(.notConfigured, "请先登录")
        let badRequest = SourceError(.invalidResponse, "HTTP 400", httpStatus: 400)
        XCTAssertFalse(HomeViewModel.isTransientAggregate([]))
        XCTAssertFalse(HomeViewModel.isTransientAggregate([CancellationError(), URLError(.cancelled)]))
        XCTAssertFalse(HomeViewModel.isTransientAggregate([server, auth]))
        XCTAssertFalse(HomeViewModel.isTransientAggregate([region]))
        XCTAssertFalse(HomeViewModel.isTransientAggregate([notConfigured]))
        XCTAssertFalse(HomeViewModel.isTransientAggregate([badRequest]))
    }
}