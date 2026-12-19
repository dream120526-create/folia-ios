import Foundation

/// Apple Music 内部 JSON 取值辅助
enum AppleMusicJSON {
    static func object(_ any: Any?) -> [String: Any] { any as? [String: Any] ?? [:] }
    static func array(_ any: Any?) -> [Any] { any as? [Any] ?? [] }
    static func string(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
}

/// Apple Music 网页 API 客户端（api.music.apple.com）。
/// 鉴权头：`Authorization: Bearer <developer token>`、`Music-User-Token: <music-user-token>`。
final class AppleMusicAPI {
    private let base = "https://api.music.apple.com/v1"
    private let session: HTTPSession
    /// 网页登录通道的兜底传输（由 AppleMusicSource 注入）：网页会话通常拿不到 developer token，
    /// 此时所有只读请求经隐藏 companion 页内 MusicKit JS 的 passthrough API 发出（自动带页内令牌）。
    @MainActor var companionTransport: (@MainActor (_ method: String, _ path: String, _ query: [String: String], _ body: [String: Any]?) async throws -> Any)?

    init(session: HTTPSession = HTTPSession(name: "appleMusic")) {
        self.session = session
    }

    /// 退出登录时清掉 API 会话 Cookie 罐，避免旧会话凭据残留。
    func clearSession() {
        session.clearCookies()
    }

    // MARK: 请求

    @MainActor
    func request(method: String, path: String, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Any {
        if let stored = AppleMusicSession.load(), stored.webChannelReady {
            do {
                return try await directRequest(method: method, path: path, query: query, body: body)
            } catch let error as SourceError where Self.shouldFallBackToCompanion(error) {
                // 1) 令牌过期/无效（401）：回退页内 passthrough，页内 MusicKit 自己续期并附带正确令牌；
                // 2) 直连 5xx/408 或响应无法解析：直连用的旧令牌/受限开发者令牌可能被 Apple 网关拒绝，
                //    而页内会话往往仍可用；回退失败时抛出 companion 的真实原因，便于定位而非笼统「服务暂不可用」。
                if let transport = companionTransport {
                    return try await transport(method, path, query, body)
                }
                throw error
            }
        }
        if let transport = companionTransport {
            return try await transport(method, path, query, body)
        }
        throw SourceError(.authRequired, "Apple Music 网页通道缺少令牌", httpStatus: 401)
    }

    /// 直连失败后是否值得改走页内 companion passthrough。
    static func shouldFallBackToCompanion(_ error: SourceError) -> Bool {
        switch error.code {
        case .authRequired:
            return true
        case .network:
            guard !error.isConnectivityFailure else { return false }
            let status = error.httpStatus ?? 0
            return status >= 500 || status == 408
        case .invalidResponse:
            let status = error.httpStatus ?? 0
            // HTTP 408 由 mapHTTPError 归为 invalidResponse（非 5xx 分支），同样值得换页内通道重试。
            return status == 0 || status >= 500 || status == 408
        case .unknown:
            // 直连 URLSession 的非典型传输/系统错误（TLS、WKError 等）统一落 unknown；仅取消不重试。
            let lower = error.message.lowercased()
            return !lower.contains("取消") && !lower.contains("cancel")
        default:
            return false
        }
    }

    private func directRequest(method: String, path: String, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Any {
        guard let stored = AppleMusicSession.load(), stored.webChannelReady else {
            throw SourceError(.authRequired, "Apple Music 网页通道缺少令牌", httpStatus: 401)
        }
        let headers: [String: String] = [
            "Authorization": "Bearer \(stored.developerToken)",
            "Music-User-Token": stored.musicUserToken,
            "Accept": "application/json",
        ]
        var requestHeaders = headers
        let response: HTTPResponse
        do {
            if let body {
                requestHeaders["Content-Type"] = "application/json"
                response = try await session.request(method, base + path, query: query, headers: requestHeaders,
                                                     body: try JSONSerialization.data(withJSONObject: body))
            } else {
                response = try await session.request(method, base + path, query: query, headers: requestHeaders)
            }
        } catch {
            throw Self.mapHTTPError(error)
        }
        if response.statusCode == 401 {
            throw SourceError(.authRequired, "Apple Music 登录态已失效", httpStatus: 401)
        }
        if response.statusCode == 403 {
            throw SourceError(.regionBlocked, "Apple Music 该地区/会员权益不可用", httpStatus: 403)
        }
        do { return try response.json() }
        catch { throw SourceError(.invalidResponse, "Apple Music 响应解析失败") }
    }

    static func mapHTTPError(_ error: Error) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                switch status {
                case 401: return SourceError(.authRequired, "Apple Music 登录态已失效", httpStatus: status)
                case 403: return SourceError(.regionBlocked, "Apple Music 权益或地区受限", httpStatus: status)
                case 429: return SourceError(.rateLimited, "Apple Music 请求过于频繁", httpStatus: status)
                case 500...599: return SourceError(.network, "Apple Music 服务暂不可用", httpStatus: status)
                default: return SourceError(.invalidResponse, "Apple Music 请求失败", httpStatus: status)
                }
            case .transport(let underlying):
                if underlying is CancellationError { return SourceError(.unknown, "请求已取消。") }
                return SourceError.transport(underlying, message: "Apple Music 网络错误：\(underlying.localizedDescription)")
            case .invalidURL(let url): return SourceError(.invalidResponse, "Apple Music 地址无效: \(url)")
            }
        }
        return SourceError(.unknown, error.localizedDescription)
    }

    // MARK: 店铺区 / 账号

    func resolveStorefront() async throws -> String {
        if let stored = AppleMusicSession.load(), !stored.storefront.isEmpty { return stored.storefront }
        let json = try await request(method: "GET", path: "/me/storefront") as? [String: Any] ?? [:]
        let data = AppleMusicJSON.array(json["data"])
        guard let first = data.first, let store = AppleMusicJSON.object(first)["id"] as? String,
              !store.isEmpty else {
            throw SourceError(.regionBlocked, "无法确定 Apple Music 店铺区")
        }
        var session = AppleMusicSession.load() ?? AppleMusicSession(developerToken: "", musicUserToken: "", storefront: store, account: nil)
        session.storefront = store
        session.save()
        return store
    }

    func socialProfile() async throws -> UserAccount {
        let json = try await request(method: "GET", path: "/me/social-profile") as? [String: Any] ?? [:]
        let data = AppleMusicJSON.array(json["data"])
        guard !data.isEmpty else {
            // 部分 Apple ID 没有 social-profile；退化为按 music-user-token 生成稳定账号标识（对齐上游 accountStatus）。
            let token = AppleMusicSession.load()?.musicUserToken ?? ""
            guard !token.isEmpty else { throw SourceError(.authRequired, "Apple Music 账号资料缺失", httpStatus: 401) }
            let digest = SourceCrypto.sha256Hex("folia-apple-music:music-user-token:\(token)")
            return UserAccount(id: String(digest.prefix(24)), nickname: "Apple Music", avatarUrl: nil)
        }
        let first = data.first
        let item = AppleMusicJSON.object(first)
        let attrs = AppleMusicJSON.object(item["attributes"])
        let id = AppleMusicJSON.string(item["id"])
        let name = AppleMusicJSON.string(attrs["name"])
        let artwork = AppleMusicJSON.object(attrs["artwork"])
        let avatar = Self.artworkURL(AppleMusicJSON.string(artwork["url"]))
        guard !id.isEmpty else { throw SourceError(.invalidResponse, "Apple Music 账号资料缺失") }
        return UserAccount(id: id, nickname: name.isEmpty ? "Apple Music" : name, avatarUrl: avatar.isEmpty ? nil : avatar)
    }

    // MARK: 目录 / 资料库

    func search(term: String, storefront: String, limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/catalog/\(storefront)/search",
                                    query: ["term": term, "types": "songs", "limit": String(limit), "offset": String(offset)])
            as? [String: Any] ?? [:]
        let results = AppleMusicJSON.object(json["results"])
        let songs = AppleMusicJSON.object(results["songs"])
        return AppleMusicJSON.array(songs["data"])
    }

    func song(id: String, storefront: String) async throws -> [String: Any]? {
        let json = try await request(method: "GET", path: "/catalog/\(storefront)/songs/\(id)") as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"]).first as? [String: Any]
    }

    func albumTracks(id: String, storefront: String, limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/catalog/\(storefront)/albums/\(id)/tracks",
                                    query: ["limit": String(limit), "offset": String(offset)]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func artistSongs(id: String, storefront: String, limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/catalog/\(storefront)/artists/\(id)/view/top-songs",
                                    query: ["limit": String(limit), "offset": String(offset)]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func librarySongs(limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/me/library/songs",
                                    query: ["limit": String(limit), "offset": String(offset), "include": "catalog"]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func libraryAlbums(limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/me/library/albums",
                                    query: ["limit": String(limit), "offset": String(offset)]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func playlists(limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/me/library/playlists",
                                    query: ["limit": String(limit), "offset": String(offset), "extend": "tags"]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func playlistTracks(id: String, limit: Int, offset: Int) async throws -> [Any] {
        let json = try await request(method: "GET", path: "/me/library/playlists/\(id)/tracks",
                                    query: ["limit": String(limit), "offset": String(offset), "include": "catalog"]) as? [String: Any] ?? [:]
        return AppleMusicJSON.array(json["data"])
    }

    func lyrics(songId: String, storefront: String) async throws -> String? {
        let json = try await request(method: "GET", path: "/catalog/\(storefront)/songs/\(songId)/syllable-lyrics") as? [String: Any] ?? [:]
        let data = AppleMusicJSON.array(json["data"])
        guard let first = data.first else { return nil }
        let root = AppleMusicJSON.object(first)
        let attrs = AppleMusicJSON.object(root["attributes"])
        let ttml = AppleMusicJSON.string(attrs["ttml"])
        return ttml.isEmpty ? nil : ttml
    }

    // MARK: 红心

    func setFavorite(songId: String, liked: Bool) async throws {
        let isLibrary = songId.hasPrefix("i.")
        let idsKey = isLibrary ? "ids[library-songs]" : "ids[songs]"
        let method: String = liked ? "POST" : "DELETE"
        do {
            _ = try await request(method: method, path: "/me/favorites", query: [idsKey: songId])
        } catch let error as SourceError where isLibrary && [400, 403, 404, 405, 422].contains(error.httpStatus ?? 0) {
            // 上传歌曲走旧版评分路由兜底（对齐上游 updateFavorite）
            let ratingPath = "/me/ratings/library-songs/\(songId)"
            if liked {
                _ = try await request(method: "PUT", path: ratingPath,
                                      body: ["type": "rating", "attributes": ["value": 1]])
            } else {
                _ = try await request(method: "DELETE", path: ratingPath)
            }
        }
    }

    // MARK: 归一化

    static func artworkURL(_ url: String) -> String {
        guard !url.isEmpty else { return "" }
        return url.replacingOccurrences(of: "{w}x{h}", with: "512x512")
    }

    static func song(fromItem any: Any?) -> Song? {
        let item = AppleMusicJSON.object(any)
        let attrs = AppleMusicJSON.object(item["attributes"])
        let playParams = AppleMusicJSON.object(attrs["playParams"])
        let catalogId = AppleMusicJSON.string(playParams["catalogId"])
        let itemId = AppleMusicJSON.string(item["id"])
        let id = catalogId.isEmpty ? itemId : catalogId
        guard !id.isEmpty else { return nil }
        let title = AppleMusicJSON.string(attrs["name"])
        let artistName = AppleMusicJSON.string(attrs["artistName"])
        let albumName = AppleMusicJSON.string(attrs["albumName"])
        let artwork = AppleMusicJSON.object(attrs["artwork"])
        let cover = artworkURL(AppleMusicJSON.string(artwork["url"]))
        let durationMs = AppleMusicJSON.int(attrs["durationInMillis"])
        let relationships = AppleMusicJSON.object(item["relationships"])
        let artistRel = AppleMusicJSON.object(relationships["artists"])
        let artistData = AppleMusicJSON.array(artistRel["data"])
        let artists: [ArtistRef]
        if !artistData.isEmpty {
            artists = artistData.map { entry in
                let d = AppleMusicJSON.object(entry)
                let a = AppleMusicJSON.object(d["attributes"])
                return ArtistRef(id: AppleMusicJSON.string(d["id"]), name: AppleMusicJSON.string(a["name"]))
            }
        } else {
            artists = [ArtistRef(id: "", name: artistName)]
        }
        let albumRel = AppleMusicJSON.object(relationships["albums"])
        let albumData = AppleMusicJSON.array(albumRel["data"])
        let album: AlbumRef?
        if let albumEntry = albumData.first {
            let d = AppleMusicJSON.object(albumEntry)
            let a = AppleMusicJSON.object(d["attributes"])
            album = AlbumRef(id: AppleMusicJSON.string(d["id"]), name: AppleMusicJSON.string(a["name"]),
                             coverUrl: artworkURL(AppleMusicJSON.string(AppleMusicJSON.object(a["artwork"])["url"])))
        } else {
            album = AlbumRef(id: "", name: albumName, coverUrl: cover)
        }
        var data: [String: JSONValue] = ["appleMusicId": .string(id)]
        if AppleMusicJSON.string(playParams["id"]).isEmpty == false {
            data["playParamsId"] = .string(AppleMusicJSON.string(playParams["id"]))
        }
        var song = Song(source: "appleMusic", id: id, title: title, artists: artists,
                        album: album, durationMs: durationMs, coverUrl: cover.isEmpty ? nil : cover,
                        lyricIds: ["appleMusic": id], data: data)
        song.publicId = id
        return song
    }

    static func collection(fromItem any: Any) -> PlaylistSummary? {
        let item = AppleMusicJSON.object(any)
        let attrs = AppleMusicJSON.object(item["attributes"])
        let id = AppleMusicJSON.string(item["id"])
        guard !id.isEmpty else { return nil }
        let name = AppleMusicJSON.string(attrs["name"])
        let artwork = AppleMusicJSON.object(attrs["artwork"])
        let cover = artworkURL(AppleMusicJSON.string(artwork["url"]))
        let trackCount = AppleMusicJSON.int(attrs["trackCount"])
        return PlaylistSummary(source: "appleMusic", id: id, name: name, coverUrl: cover.isEmpty ? nil : cover,
                              trackCount: trackCount)
    }
}
