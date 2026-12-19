import Foundation
import WebKit
import UIKit

// MARK: - Apple Music WKWebView companion 驱动（ExternalPlaybackDriving）
//
// 上游为 WebView companion：跑 music.apple.com 页内 MusicKit JS，external 播放路线（DRM 在 WebView
// 内解）。iOS 复刻：持久化 WKWebsiteDataStore 保留登录 cookie；隐藏 WKWebView 加载店铺区页面；
// evaluateJavaScript（callAsyncJavaScript）注入页内 MusicKit JS 控制 play/pause/resume/seek/
// setVolume/status。JS 表达式对齐上游 companionRequests.cjs readFromPage：
//   mk = window.MusicKit.getInstance()
//   playSong: mk.setQueue({song: catalogId, startPlaying:false, startTime: startSec}) → mk.play()
//   pause: mk.pause()；resume: mk.play()；seek: mk.seekToTime(seconds)；setVolume: mk.volume = v
//   status: mk.nowPlayingItem.attributes.playParams.catalogId || item.id；isPlaying；currentPlaybackTime；
//           attributes.durationInMillis

@MainActor
final class AppleMusicCompanionDriver: ExternalPlaybackDriving {

    private let dataStore: WKWebsiteDataStore
    private var webView: WKWebView?
    private var companionLoaded = false
    private var musicKitReady = false
    private var storefront: String

    // MARK: - 注入脚本（WKWebView callAsyncJavaScript 语义）
    // callAsyncJavaScript 把 arguments 的键作为「具名顶层变量」注入函数作用域（path/options/...），
    // 并不存在 arguments.path 这种属性访问。过去所有脚本都写成了 arguments.xxx，运行时取到
    // undefined → 抛 TypeError（WKError）→ 被误报成「服务暂时不可用」。脚本独立成 static 便于单测直接验证。

    static let playJavaScript = """
    const mk = window.MusicKit && window.MusicKit.getInstance();
    if (!mk) return { ok: false, error: 'not-ready' };
    await mk.setQueue({ song: catalogId, startPlaying: false, startTime: startSec });
    await mk.play();
    return { ok: true };
    """

    static let seekJavaScript = """
    const mk = window.MusicKit && window.MusicKit.getInstance();
    if (mk && typeof mk.seekToTime === 'function') await mk.seekToTime(seconds);
    return { ok: true };
    """

    static let setVolumeJavaScript = """
    const mk = window.MusicKit && window.MusicKit.getInstance();
    if (mk && typeof mk.volume === 'number') mk.volume = volume;
    return { ok: true };
    """

    static let webRequestJavaScript = """
    const mk = window.MusicKit && window.MusicKit.getInstance && window.MusicKit.getInstance();
    if (!mk) return { ok: false, error: 'not-ready', status: 0 };
    const modern = mk.api && mk.api.v3;
    const legacy = mk.api;
    const call = (modern && typeof modern.music === 'function') ? modern.music.bind(modern)
      : (legacy && typeof legacy.music === 'function')
        ? (p, q, opts) => opts ? legacy.music(p, q, opts.fetchOptions) : legacy.music(p, q)
        : null;
    if (!call) return { ok: false, error: 'api-unavailable', status: 0 };
    if (typeof path !== 'string' || !path) return { ok: false, error: 'bad-path', status: 0 };
    const tryPaths = [path];
    const alt = path.startsWith('/') ? path.slice(1) : '/' + path;
    tryPaths.push(alt);
    const methodName = (typeof method === 'string' && method) ? method : 'GET';
    const mutating = methodName !== 'GET';
    const extra = {};
    if (mutating) {
      const fetchOptions = { method: methodName };
      if (bodyText && bodyText.length) {
        fetchOptions.body = bodyText;
        fetchOptions.headers = { 'Content-Type': 'application/json' };
      }
      extra.fetchOptions = fetchOptions;
    }
    let lastError = '';
    for (const pth of tryPaths) {
      try {
        const result = mutating
          ? await call(pth, options || {}, extra)
          : await call(pth, options || {});
        const status = Number(result && result.status) || 0;
        const data = (result && result.data) || {};
        return { ok: true, status: status || 200, data: JSON.parse(JSON.stringify(data)) };
      } catch (e) {
        lastError = String((e && e.message) || e);
        const status = Number((e && (e.status || e.statusCode || (e.response && e.response.status))) || 0);
        if (status === 401 || status === 403) return { ok: false, error: lastError, status: status };
        if (mutating) return { ok: false, error: lastError, status: status };
      }
    }
    return { ok: false, error: lastError || 'request-failed', status: 0 };
    """

    init(storefront: String) {
        self.storefront = storefront
        self.dataStore = .default()
    }

    // MARK: - 页面加载

    /// 加载 companion 页面并等待页内 MusicKit 实例就绪（getInstance 可用）；已就绪直接返回。
    /// 之前的实现 load 后立即返回，ensureLoaded 后紧接的 evaluate 全落在还没配置好的页面上（not-ready）。
    func ensureLoaded() async {
        if companionLoaded && musicKitReady { return }
        if !companionLoaded {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = dataStore
            config.mediaTypesRequiringUserActionForPlayback = []
            let view = WKWebView(frame: .zero, configuration: config)
            webView = view
            musicKitReady = false
            // 隐藏 WKWebView 也要挂进窗口：不挂窗口时 WebKit 可能把页面当 hidden，
            // 隐藏页的媒体加载/播放会被推迟或暂停（上游 Windows companion 有同样的 visibility pin，
            // 见 sources/appleMusic/main/nativeSpawn.cjs）。1×1 透明挂到窗口角落，不挡任何按钮。
            attachToVisibleWindow(view)
            let path = storefront.isEmpty ? "" : "/\(storefront)/"
            guard let url = URL(string: "https://music.apple.com\(path)") else { return }
            view.load(URLRequest(url: url))
            companionLoaded = true
        }
        guard !musicKitReady else { return }
        // 页面加载 + MusicKit JS 配置完成需要数秒；就绪前所有 evaluate 只会拿到 not-ready。
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if await probeMusicKitReady() {
                musicKitReady = true
                return
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
    }

    /// 页内 MusicKit 实例是否已配置可用。
    /// 1×1 透明 WKWebView 挂进当前窗口，让 WebKit 认为页面可见（visibilityState=visible）。
    private func attachToVisibleWindow(_ view: WKWebView) {
        guard view.superview == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return }
        view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        view.alpha = 0.01
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        window.addSubview(view)
    }

    private func probeMusicKitReady() async -> Bool {
        guard let view = webView else { return false }
        let js = "try { return !!(window.MusicKit && window.MusicKit.getInstance && window.MusicKit.getInstance()); } catch (e) { return false; }"
        let value = try? await view.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        return (value as? Bool) == true
    }

    /// 更新店铺区（账号读到后回填）；下次 ensureLoaded 时按新店铺区加载。
    func updateStorefront(_ storefront: String) {
        self.storefront = storefront
        companionLoaded = false
        musicKitReady = false
    }

    // MARK: - 页内 JS 执行

    /// 执行一段 async JS；`arguments` 以 JSON 值注入，避免字符串拼接。返回页面回传对象。
    private func evaluate(_ functionBody: String, arguments: [String: Any] = [:]) async throws -> Any? {
        guard let view = webView else {
            throw SourceError(.notAvailable, "Apple Music companion 页面尚未加载")
        }
        return try await view.callAsyncJavaScript(functionBody, arguments: arguments, in: nil, contentWorld: .page)
    }

    // MARK: - ExternalPlaybackDriving

    func play(song: Song, startSec: Double) async throws {
        await ensureLoaded()
        let result = try await evaluate(Self.playJavaScript, arguments: ["catalogId": song.id, "startSec": startSec])
        let dict = result as? [String: Any]
        if dict?["ok"] as? Bool != true {
            let reason = dict?["error"] as? String ?? "playback-failed"
            throw SourceError(.notAvailable, "Apple Music companion 播放失败: \(reason)")
        }
    }

    func pause() async {
        await ensureLoaded()
        _ = try? await evaluate("const mk = window.MusicKit && window.MusicKit.getInstance(); if (mk) await mk.pause(); return { ok: true };")
    }

    func resume() async {
        await ensureLoaded()
        _ = try? await evaluate("const mk = window.MusicKit && window.MusicKit.getInstance(); if (mk) await mk.play(); return { ok: true };")
    }

    func seek(to seconds: Double) async {
        await ensureLoaded()
        _ = try? await evaluate(Self.seekJavaScript, arguments: ["seconds": seconds])
    }

    func setVolume(_ volume: Float) async {
        await ensureLoaded()
        _ = try? await evaluate(Self.setVolumeJavaScript, arguments: ["volume": Double(volume)])
    }

    func status() async -> ExternalPlaybackStatus? {
        await ensureLoaded()
        let body = """
        const mk = window.MusicKit && window.MusicKit.getInstance();
        if (!mk) return null;
        const item = mk.nowPlayingItem;
        const params = (item && item.attributes && item.attributes.playParams) || {};
        const id = params.catalogId || (item && item.id) || '';
        const duration = Number(item && item.attributes && item.attributes.durationInMillis) || 0;
        return {
          songId: id,
          isPlaying: mk.isPlaying === true,
          positionSec: Number(mk.currentPlaybackTime) || 0,
          durationSec: duration / 1000
        };
        """
        guard let result = try? await evaluate(body),
              let dict = result as? [String: Any] else { return nil }
        let songId = dict["songId"] as? String
        let isPlaying = dict["isPlaying"] as? Bool ?? false
        let positionSec = (dict["positionSec"] as? NSNumber)?.doubleValue ?? 0
        let durationSec = (dict["durationSec"] as? NSNumber)?.doubleValue ?? 0
        return ExternalPlaybackStatus(songId: songId, isPlaying: isPlaying,
                                      positionSec: positionSec, durationSec: durationSec)
    }

    func stop() async {
        await pause()
    }

    /// 退出登录时销毁 companion 页面：先尽力 `mk.unauthorize()`，再停止加载/卸载页面。
    /// 仅清 WKWebsiteDataStore 不足以影响仍然存活的 WKWebView 内存态页面与播放引擎持有引用。
    func invalidate() async {
        if let view = webView, musicKitReady {
            let js = """
            try {
              const mk = window.MusicKit && window.MusicKit.getInstance && window.MusicKit.getInstance();
              if (mk && typeof mk.unauthorize === 'function') { await mk.unauthorize(); }
            } catch (e) {}
            return true;
            """
            _ = try? await view.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        }
        webView?.stopLoading()
        webView?.loadHTMLString("<html><body></body></html>", baseURL: nil)
        webView?.removeFromSuperview()
        webView = nil
        companionLoaded = false
        musicKitReady = false
    }

    // MARK: - 页内 Apple Music API 直通（与上游 companionRequests.cjs 同路线）

    /// 通过页内 MusicKit JS 的 passthrough API（`mk.api.v3.music(path, options)`）发起只读请求。
    /// MusicKit 会自动为请求附带页面的 developer token 与 music-user-token，因此不依赖从页面抠令牌
    /// （`mk.developerToken` 在真机上可能取不到）。`path` 形如 `v1/me/library/playlists`。
    /// 返回 Apple Music REST 响应体（含 `data` 字段的 JSON 对象）；HTTP 级失败映射为 SourceError。
    func webRequest(path: String, query: [String: String], method: String = "GET", body: [String: Any]? = nil) async throws -> Any {
        await ensureLoaded()
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        // AppleMusicAPI 的 path 相对 api.music.apple.com/v1 书写；页内 MusicKit passthrough 需完整 `v1/...`。
        let normalized = relative.hasPrefix("v1/") ? relative : "v1/" + relative
        var bodyString = ""
        if let body, let encoded = try? JSONSerialization.data(withJSONObject: body),
           let text = String(data: encoded, encoding: .utf8) {
            bodyString = text
        }
        let result: Any?
        do {
            result = try await evaluate(Self.webRequestJavaScript, arguments: [
                "path": normalized, "options": query, "method": method, "bodyText": bodyString,
            ])
        } catch {
            // callAsyncJavaScript 抛出的多是 WKError（站点脚本异常/桥接失败），不能一律当网络差；
            // 只有真正的 URLError 连通性错误才标 isConnectivityFailure。
            throw SourceError.transport(error, message: "Apple Music 网页通道请求失败: \(error.localizedDescription)")
        }
        guard let dict = result as? [String: Any] else {
            throw SourceError(.invalidResponse, "Apple Music 网页通道响应无法解析")
        }
        if dict["ok"] as? Bool == true {
            let status = AppleMusicJSON.int(dict["status"]) ?? 200
            let data = dict["data"] ?? [:]
            let dataDict = AppleMusicJSON.object(data)
            if status >= 400 || !AppleMusicJSON.array(dataDict["errors"]).isEmpty {
                switch status {
                case 401: throw SourceError(.authRequired, "Apple Music 登录态已失效", httpStatus: 401)
                case 403: throw SourceError(.regionBlocked, "Apple Music 该地区/会员权益不可用", httpStatus: 403)
                case 404: throw SourceError(.notAvailable, "Apple Music 资源不存在", httpStatus: 404)
                default: throw SourceError(.invalidResponse, "Apple Music 请求失败（HTTP \(status)）", httpStatus: status)
                }
            }
            return data
        }
        let status = AppleMusicJSON.int(dict["status"]) ?? 0
        let message = AppleMusicJSON.string(dict["error"])
        switch status {
        case 401: throw SourceError(.authRequired, "Apple Music 登录态已失效", httpStatus: status)
        case 403: throw SourceError(.regionBlocked, "Apple Music 拒绝访问（可能受版权/地区/会员权益限制）", httpStatus: status)
        case 404: throw SourceError(.notAvailable, "Apple Music 资源不存在", httpStatus: 404)
        default: throw SourceError(.invalidResponse, "Apple Music 网页通道失败: \(message.isEmpty ? "unknown" : message)", httpStatus: status)
        }
    }

    // MARK: - 账号 / 店铺区（页内 MusicKit JS 读取）

    /// 读账号：social-profile 优先；无资料时以 mk.musicUserToken 兜底标识（对齐上游 accountStatus）。
    func readAccount() async throws -> UserAccount {
        await ensureLoaded()
        let body = """
        const mk = window.MusicKit && window.MusicKit.getInstance();
        if (!mk) return { ok: false, error: 'not-ready' };
        const call = (mk.api && mk.api.v3 && typeof mk.api.v3.music === 'function') ? mk.api.v3.music.bind(mk.api.v3)
          : (mk.api && typeof mk.api.music === 'function') ? mk.api.music.bind(mk.api) : null;
        let identity = ''; let nickname = ''; let avatarUrl = '';
        if (call) {
          try {
            const profile = await call('v1/me/social-profile');
            const item = profile && profile.data && profile.data.data && profile.data.data[0];
            if (item) {
              identity = (typeof item.id === 'string' && item.id.length <= 512) ? item.id : '';
              nickname = (item.attributes && typeof item.attributes.name === 'string') ? item.attributes.name : '';
              const art = item.attributes && item.attributes.artwork && item.attributes.artwork.url;
              if (typeof art === 'string' && art.length <= 2048) { try { const u = new URL(art); if (u.protocol === 'https:') avatarUrl = art; } catch {} }
            }
          } catch {}
        }
        if (!identity) {
          const token = typeof mk.musicUserToken === 'string' ? mk.musicUserToken : '';
          if (token) identity = 'music-user-token:' + token;
        }
        if (!identity) return { ok: false, error: 'identity-unavailable' };
        return { ok: true, data: { id: identity, nickname: nickname, avatarUrl: avatarUrl } };
        """
        let result = try await evaluate(body)
        let dict = result as? [String: Any]
        guard dict?["ok"] as? Bool == true, let data = dict?["data"] as? [String: Any] else {
            let reason = dict?["error"] as? String ?? "identity-unavailable"
            throw SourceError(.authRequired, "Apple Music 账号不可用: \(reason)")
        }
        let identity = AppleMusicJSON.string(data["id"])
        let nickname = AppleMusicJSON.string(data["nickname"]).isEmpty ? "Apple Music" : AppleMusicJSON.string(data["nickname"])
        let avatar = AppleMusicJSON.string(data["avatarUrl"])
        // 账号 id 落 SHA-256 前 24 位（与其它音源一致，不把身份标识直接带进队列）。
        let digest = SourceCrypto.sha256Hex("folia-apple-music:\(identity)")
        return UserAccount(id: String(digest.prefix(24)), nickname: nickname, avatarUrl: avatar.isEmpty ? nil : avatar)
    }

    /// 读登录凭据：页内 MusicKit 实例暴露的 developerToken / musicUserToken。
    /// 仅回传本机内存用于 Keychain 落盘，不写日志。
    func readTokens() async -> (developerToken: String, musicUserToken: String) {
        await ensureLoaded()
        let body = """
        const mk = window.MusicKit && window.MusicKit.getInstance && window.MusicKit.getInstance();
        if (!mk) return { ok: false };
        return {
          ok: true,
          developerToken: typeof mk.developerToken === 'string' ? mk.developerToken : '',
          musicUserToken: typeof mk.musicUserToken === 'string' ? mk.musicUserToken : ''
        };
        """
        guard let result = try? await evaluate(body), let dict = result as? [String: Any] else {
            return ("", "")
        }
        return (AppleMusicJSON.string(dict["developerToken"]), AppleMusicJSON.string(dict["musicUserToken"]))
    }

    /// 读店铺区：mk.api.v3.music('v1/me/storefront') → data.data[0].id。
    func readStorefront() async throws -> String {
        await ensureLoaded()
        let body = """
        const mk = window.MusicKit && window.MusicKit.getInstance();
        if (!mk) return { ok: false, error: 'not-ready' };
        const call = (mk.api && mk.api.v3 && typeof mk.api.v3.music === 'function') ? mk.api.v3.music.bind(mk.api.v3)
          : (mk.api && typeof mk.api.music === 'function') ? mk.api.music.bind(mk.api) : null;
        if (!call) return { ok: false, error: 'not-ready' };
        const answer = await call('v1/me/storefront');
        const id = answer && answer.data && answer.data.data && answer.data.data[0] && answer.data.data[0].id;
        if (typeof id !== 'string' || !/^[a-z]{2}$/.test(id)) return { ok: false, error: 'storefront-unavailable' };
        return { ok: true, data: { storefront: id } };
        """
        let result = try await evaluate(body)
        let dict = result as? [String: Any]
        guard dict?["ok"] as? Bool == true, let data = dict?["data"] as? [String: Any] else {
            throw SourceError(.regionBlocked, "Apple Music 店铺区不可用")
        }
        return AppleMusicJSON.string(data["storefront"])
    }
}
