import Foundation
import WebKit

// MARK: - 网页登录会话清理器
//
// 退登只清 Keychain 不够：Apple Music companion / 可见 LoginWebView 共用
// WKWebsiteDataStore.default()，YouTube Music / Spotify 登录页也写同一个持久化 store。
// 如果 Cookie、LocalStorage、IndexedDB 还留着，重新打开登录页时站点会立刻自动登录
// （Apple Music 页内 MusicKit.isAuthorized 甚至会被登录页探测定时器捕获并自动完成登录）。
// 因此每个使用网页登录的音源在 logout() 时必须同步清掉自己域下的 WK 数据 + HTTP Cookie 罐。

@MainActor
enum WebSessionCleaner {

    /// Apple Music（music.apple.com / idmsa.apple.com / appleid.apple.com / icloud.com）
    nonisolated static let appleMusicDomains = [
        "apple.com", "apple.com.cn", "icloud.com", "mzstatic.com",
    ]

    /// YouTube Music / Google 登录
    nonisolated static let youtubeMusicDomains = [
        "youtube.com", "youtu.be", "google.com", "google.com.hk",
        "googleusercontent.com", "gstatic.com", "googlevideo.com", "googleapis.com",
    ]

    /// Spotify OAuth 登录页
    nonisolated static let spotifyDomains = [
        "spotify.com", "scdn.co", "spoti.fi", "spotifycdn.com",
    ]

    // MARK: 纯函数：域名后缀匹配（单测覆盖）

    /// host 与 domain 相同，或 host 是 domain 的子域（music.apple.com → apple.com）。
    /// 同时兼容 Cookie 域带前导点（`.apple.com`）与大小写差异；`notapple.com` 不会命中 `apple.com`。
    nonisolated static func host(_ rawHost: String, matches domain: String) -> Bool {
        let normalizedHost = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let normalizedDomain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard !normalizedHost.isEmpty, !normalizedDomain.isEmpty else { return false }
        return normalizedHost == normalizedDomain || normalizedHost.hasSuffix("." + normalizedDomain)
    }

    nonisolated static func host(_ rawHost: String, matchesAny domains: [String]) -> Bool {
        domains.contains { host(rawHost, matches: $0) }
    }

    // MARK: 清理

    /// 清理指定域名下的网页会话数据：
    /// 1. WKWebsiteDataStore.default() 的 HTTP Cookie（含 HttpOnly）
    /// 2. WKWebsiteDataStore.default() 的 LocalStorage / IndexedDB / Cache / ServiceWorker 等全部记录
    /// 3. 进程内 HTTPCookieStorage.shared 中同域残留
    static func clear(domains: [String], store: WKWebsiteDataStore = .default()) async {
        guard !domains.isEmpty else { return }

        // 1. WK cookie store
        let cookies = await allCookies(in: store)
        let matchingCookies = cookies.filter { host($0.domain, matchesAny: domains) }
        for cookie in matchingCookies {
            await deleteCookie(cookie, in: store)
        }

        // 2. WK website data records（LocalStorage / IndexedDB / 缓存 / Service Worker 等）
        let records = await allDataRecords(in: store)
        let matchingRecords = records.filter { host($0.displayName, matchesAny: domains) }
        if !matchingRecords.isEmpty {
            await removeDataRecords(matchingRecords, in: store)
        }

        // 3. 其它 URLSession / WebKit 共享 Cookie 存储中的残留
        if let sharedCookies = HTTPCookieStorage.shared.cookies {
            for cookie in sharedCookies where host(cookie.domain, matchesAny: domains) {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    private static func allCookies(in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HTTPCookie], Never>) in
            store.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private static func deleteCookie(_ cookie: HTTPCookie, in store: WKWebsiteDataStore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.httpCookieStore.delete(cookie) {
                continuation.resume()
            }
        }
    }

    private static func allDataRecords(in store: WKWebsiteDataStore) async -> [WKWebsiteDataRecord] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[WKWebsiteDataRecord], Never>) in
            store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
                continuation.resume(returning: records)
            }
        }
    }

    private static func removeDataRecords(_ records: [WKWebsiteDataRecord], in store: WKWebsiteDataStore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records) {
                continuation.resume()
            }
        }
    }
}