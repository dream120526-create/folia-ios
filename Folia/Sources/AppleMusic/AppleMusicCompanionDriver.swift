import Foundation
import WebKit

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
        let body = """
        const mk = window.MusicKit && window.MusicKit.getInstance();
        if (!mk) return { ok: false, error: 'not-ready' };
        await mk.setQueue({ song: arguments.catalogId, startPlaying: false, startTime: arguments.startSec });
        await mk.play();
        return { ok: true };
        """
        let result = try await evaluate(body, arguments: ["catalogId": song.id, "startSec": startSec])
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
        _ = try? await evaluate(
            "const mk = window.MusicKit && window.MusicKit.getInstance(); if (mk && typeof mk.seekToTime === 'function') await mk.seekToTime(arguments.seconds); return { ok: true };",
            arguments: ["seconds": seconds])
    }

    func setVolume(_ volume: Float) async {
        await ensureLoaded()
        _ = try? await evaluate(
            "const mk = window.MusicKit && window.MusicKit.getInstance(); if (mk && typeof mk.volume === 'number') mk.volume = arguments.volume; return { ok: true };",
            arguments: ["volume": Double(volume)])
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
