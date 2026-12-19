import Foundation

/// 波点内部 JSON 取值辅助
enum BodianJSON {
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

/// 波点 HTTP 通道（对齐 bodian-music-api http.cjs）。
final class BodianAPI {
    let apiOrigin = "https://bd-api.kuwo.cn"
    let lyricOrigin = "https://mlyric.kuwo.cn"
    private let session: HTTPSession
    private let deviceId: String

    init(session: HTTPSession = HTTPSession(name: "bodian", defaultHeaders: BodianAPI.desktopHeaders())) {
        self.session = session
        self.deviceId = BodianCrypto.deviceId()
    }

    /// 退出登录时清掉 HTTP Cookie 罐。
    func clearSession() {
        session.clearCookies()
    }

    private static func desktopHeaders() -> [String: String] {
        [
            "User-Agent": "Dart/3.3 (dart:io)",
            "plat": "win", "channel": "W1", "ver": "1.1.7", "svrver": "13",
            "api-ver": "application/json", "brand": "Windows", "net": "wifi",
            "Content-Type": "application/json", "Accept-Encoding": "gzip",
        ]
    }

    // MARK: 内部请求

    @discardableResult
    func call(path: String,
              params: [String: String] = [:],
              body: [String: Any]? = nil,
              method: String = "GET",
              signed: Bool = false,
              anonymous: Bool = false,
              lyric: Bool = false) async throws -> [String: Any] {
        guard path.hasPrefix("/"), !path.contains("..") else {
            throw SourceError(.notAvailable, "波点路径非法")
        }
        let stored = anonymous ? nil : BodianSession.load()
        if !anonymous {
            guard let stored, !stored.uid.isEmpty, !stored.token.isEmpty else {
                throw SourceError(.authRequired, "波点尚未登录")
            }
        }
        var query = params
        query["uid"] = stored?.uid ?? "-1"
        query["token"] = stored?.token ?? ""
        let bodyText: String
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.fragmentsAllowed]),
                  let text = String(data: data, encoding: .utf8) else {
                throw SourceError(.invalidResponse, "波点请求体序列化失败")
            }
            bodyText = text
        } else { bodyText = "" }
        if signed {
            query["timestamp"] = String(Int(Date().timeIntervalSince1970 * 1000))
            query["sign"] = BodianCrypto.signQuery(path: path, params: query, body: bodyText)
        }
        let origin = lyric ? lyricOrigin : apiOrigin
        var headers = BodianAPI.desktopHeaders()
        if let stored { headers["uid"] = stored.uid; headers["token"] = stored.token }
        headers["devid"] = deviceId
        headers["qimei36"] = deviceId

        let response: HTTPResponse
        do {
            response = try await session.request(method, origin + path, query: query,
                                                 headers: headers,
                                                 body: bodyText.isEmpty ? nil : Data(bodyText.utf8))
        } catch {
            throw Self.mapHTTPError(error)
        }
        let json: [String: Any]
        do { json = try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "波点响应解析失败") }

        let code = BodianJSON.int(json["code"]) ?? 200
        if code != 200 { throw Self.mapUpstreamCode(code, message: BodianJSON.string(json["msg"])) }
        return BodianJSON.object(json["data"])
    }

    static func mapUpstreamCode(_ code: Int, message: String) -> SourceError {
        switch code {
        case 407: return SourceError(.regionBlocked, message.isEmpty ? "波点该资源仅限中国大陆地区使用" : message, httpStatus: 403)
        case 11012: return SourceError(.authRequired, "波点登录态已失效", httpStatus: 401)
        case 20018: return SourceError(.notAvailable, message.isEmpty ? "波点该歌曲不可播放" : message)
        default: return SourceError(.invalidResponse, "波点请求被拒绝（code \(code)）", httpStatus: code)
        }
    }

    static func mapHTTPError(_ error: Error) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                switch status {
                case 401: return SourceError(.authRequired, "波点登录态已失效", httpStatus: status)
                case 403: return SourceError(.notAvailable, "波点无权限访问该资源（可能受版权或地区限制）", httpStatus: status)
                case 429: return SourceError(.rateLimited, "波点请求过于频繁", httpStatus: status)
                case 500...599: return SourceError(.network, "波点服务暂不可用", httpStatus: status)
                default: return SourceError(.invalidResponse, "波点请求失败", httpStatus: status)
                }
            case .transport(let underlying):
                if underlying is CancellationError { return SourceError(.unknown, "请求已取消。") }
                return SourceError.transport(underlying, message: "波点网络错误：\(underlying.localizedDescription)")
            case .invalidURL(let url): return SourceError(.invalidResponse, "波点地址无效: \(url)")
            }
        }
        return SourceError(.unknown, error.localizedDescription)
    }

    // MARK: 分页

    private func pagination(offset: Int, limit: Int) -> [String: String] {
        let rn = min(max(limit, 1), 100)
        let pn = offset / rn + 1
        return ["pn": String(pn), "rn": String(rn)]
    }

    // MARK: 目录 / 搜索

    func search(query: String, offset: Int, limit: Int) async throws -> [String: Any] {
        try await call(path: "/api/search/music/list",
                       params: ["keyword": query, "correct": "1"].merging(pagination(offset: offset, limit: limit), uniquingKeysWith: { $1 }))
    }

    func songDetail(id: String) async throws -> [String: Any] {
        try await call(path: "/api/service/music/info", params: ["musicId": id])
    }

    func playlistDetail(id: String, source: Int) async throws -> [String: Any] {
        try await call(path: "/api/service/playlist/info/\(id)", params: ["source": String(source)])
    }

    func playlistTracks(id: String, source: Int, offset: Int, limit: Int) async throws -> [String: Any] {
        try await call(path: "/api/service/playlist/\(id)/musicList",
                       params: ["source": String(source)].merging(pagination(offset: offset, limit: limit), uniquingKeysWith: { $1 }))
    }

    func albumDetail(id: String) async throws -> [String: Any] {
        try await call(path: "/api/service/album/\(id)")
    }

    func albumTracks(id: String, offset: Int, limit: Int) async throws -> [String: Any] {
        try await call(path: "/api/service/album/music/\(id)",
                       params: pagination(offset: offset, limit: limit))
    }

    func artistSongs(id: String, offset: Int, limit: Int) async throws -> [String: Any] {
        try await call(path: "/api/service/artist/music/\(id)",
                       params: pagination(offset: offset, limit: limit))
    }

    func artistAlbums(id: String, offset: Int, limit: Int) async throws -> [String: Any] {
        try await call(path: "/api/service/artist/album/\(id)",
                       params: pagination(offset: offset, limit: limit))
    }

    func recommendations() async throws -> [String: Any] {
        try await call(path: "/api/service/finds/playlist")
    }

    func personalFm() async throws -> [String: Any] {
        try await call(path: "/api/service/music/recommendList")
    }

    // MARK: 歌词

    /// 取原始歌词正文（data.content，base64 已解）；无歌词返回 nil。
    func lyrics(id: String) async throws -> String? {
        let query = "type=lyric&req=2&lrcx=1&rid=\(id)&songname=&artist=&corp=kuwo&fromchannel=bodian"
        let encoded = Data(query.utf8).base64EncodedString()
        let data = try await call(path: "/mobi.s", params: ["f": "bodian", "q": encoded], lyric: true)
        let content = BodianJSON.string(data["content"])
        guard !content.isEmpty else { return nil }
        guard let decoded = Data(base64Encoded: content).flatMap({ String(data: $0, encoding: .utf8) }) else {
            return content
        }
        return decoded
    }

    // MARK: 播放流

    struct BodianAudio {
        let url: String
        let quality: String
        let previewStart: Double?
        let previewEnd: Double?
    }

    func audio(id: String, quality: String, freeSign: String) async throws -> BodianAudio {
        let rightBody: [String: Any] = ["musicId": Int(id) ?? 0, "freeSign": freeSign]
        let right = try await call(path: "/api/play/music/v2/checkRight",
                                   params: ["musicId": id, "freeSign": freeSign],
                                   body: rightBody, signed: true)
        let status = BodianJSON.int(right["status"])
        if status == 3 {
            let preview = BodianJSON.object(right["audition"])
            let start = BodianJSON.double(preview["start"])
            let end = BodianJSON.double(preview["end"])
            guard let start, let end else { throw SourceError(.notAvailable, "波点试听片段不可用") }
            let previewUrl = BodianJSON.string(preview["https"]).isEmpty
                ? BodianJSON.string(preview["url"])
                : BodianJSON.string(preview["https"])
            guard !previewUrl.isEmpty, URL(string: previewUrl) != nil else {
                throw SourceError(.invalidResponse, "波点返回了无效的音频地址")
            }
            return BodianAudio(url: previewUrl, quality: "standard", previewStart: start, previewEnd: end)
        }
        if status == 7 {
            throw SourceError(.vipRequired, "波点需要额外播放权限")
        }
        guard status != nil else {
            throw SourceError(BodianSession.load() == nil ? .authRequired : .notAvailable, "波点播放权益不可用")
        }
        let format: [String: String]
        switch quality {
        case "high": format = ["format": "mp3", "br": "320kmp3"]
        case "lossless": format = ["format": "flac", "br": "2000kflac"]
        default: format = ["format": "mp3", "br": "128kmp3"]
        }
        let formatCode = format["format"] ?? "mp3"
        let formatBitrate = format["br"] ?? "128kmp3"
        let audioBody: [String: Any] = ["devId": deviceId, "musicId": Int(id) ?? 0,
                                        "format": formatCode, "br": formatBitrate, "freeSign": freeSign]
        let audio = try await call(path: "/api/play/music/v2/audioUrl",
                                   params: ["musicId": id].merging(format, uniquingKeysWith: { $1 }),
                                   body: audioBody, signed: true)
        let url = BodianJSON.string(audio["audioHttpsUrl"]).isEmpty
            ? BodianJSON.string(audio["audioUrl"])
            : BodianJSON.string(audio["audioHttpsUrl"])
        guard !url.isEmpty, URL(string: url) != nil else {
            throw SourceError(.invalidResponse, "波点返回了无效的音频地址")
        }
        return BodianAudio(url: url, quality: quality, previewStart: nil, previewEnd: nil)
    }

    // MARK: 收藏 / 歌单

    func likedSongs(offset: Int, limit: Int) async throws -> [String: Any] {
        let fond = try await call(path: "/api/service/playlist/fond", params: ["userId": Self.currentUid() ?? "-1"])
        let likedId = BodianJSON.string(fond["id"])
        guard !likedId.isEmpty else { return ["list": []] }
        return try await call(path: "/api/service/playlist/\(likedId)/musicList",
                              params: ["source": "5"].merging(pagination(offset: offset, limit: limit), uniquingKeysWith: { $1 }))
    }

    func userPlaylists() async throws -> [Any] {
        let uid = Self.currentUid() ?? "-1"
        async let owned = try await call(path: "/api/service/playlist/userCreate", params: ["userId": uid])
        async let liked = try await call(path: "/api/service/playlist/fond", params: ["userId": uid])
        let ownedData = try await owned
        let likedData = try await liked
        let lists = BodianJSON.array(ownedData["playLists"]) + BodianJSON.array(likedData["playLists"])
        return lists
    }

    func likeSong(id: String, liked: Bool) async throws {
        let uid = Self.currentUid() ?? "-1"
        let fond = try await call(path: "/api/service/playlist/fond", params: ["userId": uid])
        let fondId = BodianJSON.string(fond["id"])
        guard !fondId.isEmpty else {
            throw SourceError(.invalidResponse, "波点收藏歌单不存在")
        }
        let tracks: [Int] = [Int(id) ?? 0]
        _ = try await call(path: "/api/service/playlist/music" + (liked ? "" : "/delete"),
                           body: ["playListId": fondId, "musicIdList": tracks],
                           method: "POST", signed: true)
    }

    func playlistTracksAdd(playlistId: String, trackIds: [Int]) async throws {
        _ = try await call(path: "/api/service/playlist/music",
                           body: ["playListId": playlistId, "musicIdList": trackIds],
                           method: "POST", signed: true)
    }

    func playlistTracksDelete(playlistId: String, trackIds: [Int]) async throws {
        _ = try await call(path: "/api/service/playlist/music/delete",
                           body: ["playListId": playlistId, "musicIdList": trackIds],
                           method: "POST", signed: true)
    }

    // MARK: 扫码登录

    func qrKey() async throws -> String {
        let data = try await call(path: "/api/ucenter/login/qrCode", signed: true, anonymous: true)
        let key = BodianJSON.string(data["qrCode"])
        guard !key.isEmpty else { throw SourceError(.invalidResponse, "波点二维码 key 缺失") }
        return key
    }

    /// 返回：1 待扫 / 2 过期 / 3 已确认
    func qrStatus(key: String) async throws -> Int {
        let data = try await call(path: "/api/ucenter/login/qrCodeStatus",
                                  params: ["qrCode": key], signed: true, anonymous: true)
        return BodianJSON.int(data["status"]) ?? 1
    }

    /// 确认登录：返回 token 与用户资料。
    func qrConfirm(key: String) async throws -> (token: String, user: UserAccount) {
        let data = try await call(path: "/api/ucenter/users/login",
                                  body: ["authType": 10, "qrCode": key],
                                  method: "POST", signed: true, anonymous: true)
        let token = BodianJSON.string(data["token"])
        let userInfo = BodianJSON.object(data["userInfo"]).isEmpty ? BodianJSON.object(data["user"]) : BodianJSON.object(data["userInfo"])
        let uid = BodianJSON.string(userInfo["uid"]).isEmpty ? BodianJSON.string(userInfo["id"]) : BodianJSON.string(userInfo["uid"])
        let nickname = BodianJSON.string(userInfo["nickname"])
        let avatar = BodianJSON.string(userInfo["headImg"]).isEmpty ? BodianJSON.string(userInfo["avatarUrl"]) : BodianJSON.string(userInfo["headImg"])
        guard !token.isEmpty, !uid.isEmpty else {
            throw SourceError(.invalidResponse, "波点登录返回信息不完整")
        }
        let user = UserAccount(id: uid, nickname: nickname.isEmpty ? "波点用户" : nickname,
                               avatarUrl: avatar.isEmpty ? nil : avatar)
        return (token, user)
    }

    private static func currentUid() -> String? { BodianSession.load()?.uid }
}

extension BodianJSON {
    static func double(_ any: Any?) -> Double? {
        if let n = any as? Double { return n }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}
