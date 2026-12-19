import XCTest
@testable import Folia

// MARK: - 退登后网页会话同步清理测试
// Bug：点退登后 Keychain 会话清了，但 WKWebsiteDataStore.default() 里的
// music.apple.com / accounts.google.com Cookie 仍在，重开登录页立刻自动检测为已登录。
// 这里覆盖域名匹配边界（子域命中、伪后缀不命中）与 HTTP Cookie 罐清理。

final class LogoutWebSessionTests: XCTestCase {

    // MARK: 域名后缀匹配

    func testAppleDomainMatching() {
        XCTAssertTrue(WebSessionCleaner.host("music.apple.com", matches: "apple.com"))
        XCTAssertTrue(WebSessionCleaner.host("idmsa.apple.com", matches: "apple.com"))
        XCTAssertTrue(WebSessionCleaner.host("appleid.apple.com", matches: "apple.com"))
        XCTAssertTrue(WebSessionCleaner.host("apple.com", matches: "apple.com"))
        XCTAssertTrue(WebSessionCleaner.host(".apple.com", matches: "apple.com"))
        XCTAssertTrue(WebSessionCleaner.host("MUSIC.APPLE.COM", matches: "APPLE.COM"))
        XCTAssertFalse(WebSessionCleaner.host("notapple.com", matches: "apple.com"))
        XCTAssertFalse(WebSessionCleaner.host("music.apple.com.evil.example", matches: "apple.com"))
        XCTAssertFalse(WebSessionCleaner.host("apple.com.cn.evil.example", matches: "apple.com.cn"))
        XCTAssertFalse(WebSessionCleaner.host("", matches: "apple.com"))
        XCTAssertFalse(WebSessionCleaner.host("apple.com", matches: " "))
    }

    func testYoutubeAndGoogleDomainMatching() {
        XCTAssertTrue(WebSessionCleaner.host("music.youtube.com", matches: "youtube.com"))
        XCTAssertTrue(WebSessionCleaner.host(".youtube.com", matches: "youtube.com"))
        XCTAssertTrue(WebSessionCleaner.host("accounts.google.com", matches: "google.com"))
        XCTAssertTrue(WebSessionCleaner.host("www.google.com.hk", matches: "google.com.hk"))
        XCTAssertFalse(WebSessionCleaner.host("evilgoogle.com", matches: "google.com"))
        XCTAssertFalse(WebSessionCleaner.host("youtube.com.attacker.net", matches: "youtube.com"))
        XCTAssertFalse(WebSessionCleaner.host("google.com", matches: "accounts.google.com"))
    }

    func testDomainListsCoverLoginHostsButNotUnrelated() {
        XCTAssertTrue(WebSessionCleaner.host("music.apple.com", matchesAny: WebSessionCleaner.appleMusicDomains))
        XCTAssertTrue(WebSessionCleaner.host("idmsa.apple.com", matchesAny: WebSessionCleaner.appleMusicDomains))
        XCTAssertFalse(WebSessionCleaner.host("example.com", matchesAny: WebSessionCleaner.appleMusicDomains))

        XCTAssertTrue(WebSessionCleaner.host("music.youtube.com", matchesAny: WebSessionCleaner.youtubeMusicDomains))
        XCTAssertTrue(WebSessionCleaner.host("accounts.google.com", matchesAny: WebSessionCleaner.youtubeMusicDomains))
        XCTAssertTrue(WebSessionCleaner.host("apis.google.com", matchesAny: WebSessionCleaner.youtubeMusicDomains))
        XCTAssertFalse(WebSessionCleaner.host("music.apple.com", matchesAny: WebSessionCleaner.youtubeMusicDomains))

        XCTAssertTrue(WebSessionCleaner.host("accounts.spotify.com", matchesAny: WebSessionCleaner.spotifyDomains))
        XCTAssertTrue(WebSessionCleaner.host("open.spotify.com", matchesAny: WebSessionCleaner.spotifyDomains))
        XCTAssertFalse(WebSessionCleaner.host("music.youtube.com", matchesAny: WebSessionCleaner.spotifyDomains))
    }

    // MARK: HTTP Cookie 罐清理

    func testHTTPSessionClearCookiesRemovesStoredCookies() {
        let session = HTTPSession(name: "test-logout-\(UUID().uuidString)")
        let url = URL(string: "https://music.163.com/")!
        session.setCookies(fromHeader: "MUSIC_U=secret-token; Path=/; Max-Age=3600", for: url)
        XCTAssertNotNil(session.cookieHeader(for: url))
        session.clearCookies()
        XCTAssertNil(session.cookieHeader(for: url))
    }

    func testNeteaseLogoutClearsSessionCookies() async {
        let session = HTTPSession(name: "test-netease-\(UUID().uuidString)")
        let url = URL(string: "https://music.163.com/")!
        session.setCookies(fromHeader: "MUSIC_U=stale; Path=/; Max-Age=3600", for: url)
        XCTAssertNotNil(session.cookieHeader(for: url))

        let api = NeteaseAPI(session: session)
        let source = NeteaseSource(api: api)
        await source.logout()

        XCTAssertNil(session.cookieHeader(for: url))
        XCTAssertNil(source.currentAccount)
    }

    @MainActor
    func testNavidromeLogoutClearsServerURLAndAccount() async {
        SettingsStore.shared.set(AppSettings.navidromeServerURL, "https://navidrome.example.test")
        XCTAssertFalse(SettingsStore.shared.value(AppSettings.navidromeServerURL).isEmpty)

        await NavidromeAudioSource.shared.logout()

        XCTAssertEqual(SettingsStore.shared.value(AppSettings.navidromeServerURL), "")
        XCTAssertNil(NavidromeClient.storedAccount)
    }
}