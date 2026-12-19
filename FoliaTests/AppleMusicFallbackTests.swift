import XCTest
@testable import Folia

final class AppleMusicFallbackTests: XCTestCase {
    func testAuthRequiredFallsBackToCompanion() {
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.authRequired, "token expired", httpStatus: 401)))
    }

    func testServerErrorsFallBackButConnectivityAndClientErrorsDoNot() {
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.network, "Apple Music 服务暂不可用", httpStatus: 500)))
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.network, "Apple Music 服务暂不可用", httpStatus: 503)))
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.network, "timeout", httpStatus: 408)))
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.invalidResponse, "Apple Music 请求失败", httpStatus: 408)))
        // 真正的断网/离线不走 companion，避免白等 30 秒页面探测。
        let offline = SourceError(.network, "网络连接已中断", isConnectivityFailure: true)
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(offline))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.network, "请求超时，请稍后重试。")))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.network, "bad request", httpStatus: 400)))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.invalidResponse, "HTTP 404", httpStatus: 404)))
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.invalidResponse, "Apple Music 响应解析失败")))
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.invalidResponse, "HTTP 502", httpStatus: 502)))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.rateLimited, "slow down", httpStatus: 429)))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.regionBlocked, "region", httpStatus: 403)))
        // 非取消类 unknown（底层 TLS/系统传输异常）也换页内通道再试；取消绝不回退。
        XCTAssertTrue(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.unknown, "The operation couldn't be completed.")))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.unknown, "请求已取消。")))
        XCTAssertFalse(AppleMusicAPI.shouldFallBackToCompanion(SourceError(.unknown, "cancelled by user")))
    }
}