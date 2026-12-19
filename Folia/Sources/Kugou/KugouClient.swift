import Foundation

// MARK: - 酷狗 HTTP 客户端（直连网关；移植 KuGouMusicApi v1.6.0 路由与签名）
// 会话凭据（cookie/token/userid/dfid）一律 Keychain；不写 UserDefaults。

enum KugouKeychain {
    static let cookie = "kugou.cookie"
    static let token = "kugou.token"
    static let userid = "kugou.userid"
    static let dfid = "kugou.dfid"
    static let account = "kugou.account"
}

public final class KugouClient: @unchecked Sendable {

    private let session: HTTPSession
    private let gateway = "https://gateway.kugou.com"
    private let lyricsHost = "https://lyrics.kugou.com"

    public init() {
        session = HTTPPool.session("kugou")
    }

    // MARK: 会话

    public static var storedUserID: String? { Keychain.get(KugouKeychain.userid) }
    public static var storedToken: String? { Keychain.get(KugouKeychain.token) }

    public static var currentAccount: UserAccount? {
        Keychain.getJSON(UserAccount.self, for: KugouKeychain.account)
    }

    public static func saveSession(cookie: String?, token: String?, userid: String?, dfid: String?, account: UserAccount?) {
        if let cookie { Keychain.set(cookie, for: KugouKeychain.cookie) }
        if let token { Keychain.set(token, for: KugouKeychain.token) }
        if let userid { Keychain.set(userid, for: KugouKeychain.userid) }
        if let dfid { Keychain.set(dfid, for: KugouKeychain.dfid) }
        if let account { Keychain.setJSON(account, for: KugouKeychain.account) }
    }

    public static func clearSession() {
        [KugouKeychain.cookie, KugouKeychain.token, KugouKeychain.userid,
         KugouKeychain.dfid, KugouKeychain.account].forEach { Keychain.delete($0) }
    }

    private var cookieHeader: String {
        var entries: [String] = []
        if let cookie = Keychain.get(KugouKeychain.cookie), !cookie.isEmpty { entries.append(cookie) }
        if let token = Keychain.get(KugouKeychain.token) { entries.append("token=\(token)") }
        if let userid = Keychain.get(KugouKeychain.userid) { entries.append("userid=\(userid)") }
        if let dfid = Keychain.get(KugouKeychain.dfid) { entries.append("dfid=\(dfid)") }
        return entries.joined(separator: "; ")
    }

    // MARK: 通用请求

    /// 通用网关请求。router 对应上游 x-router；plain 为不经安卓签名的直连主机（歌词/扫码）。
    private func gatewayRequest(path: String, method: String, params: [String: String],
                                body: [String: Any]?, router: String? = nil) async throws -> Any {
        var all = defaultParams
        for (k, v) in params { all[k] = v }

        let bodyString: String
        if let body {
            bodyString = (try? JSONSerialization.data(withJSONObject: body)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        } else {
            bodyString = ""
        }
        all["signature"] = KugouCrypto.androidSignature(params: all, body: bodyString)

        var headers: [String: String] = [
            "User-Agent": "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi",
            "kg-rc": "1", "kg-rec": "1",
        ]
        if let router { headers["x-router"] = router }
        if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }

        if method == "GET" {
            let resp = try await session.get("\(gateway)\(path)", query: all, headers: headers)
            return try envelope(resp.data, operation: path)
        } else {
            let resp = try await session.post("\(gateway)\(path)", body: Data(bodyString.utf8), headers: headers)
            return try envelope(resp.data, operation: path)
        }
    }

    /// 直连主机请求（无签名），用于歌词检索/下载与扫码登录。
    private func plainRequest(host: String, path: String, method: String,
                              query: [String: String], body: [String: Any]? = nil) async throws -> Any {
        var headers: [String: String] = [
            "User-Agent": "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0.0.0 Mobile Safari/537.36",
        ]
        if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        if method == "GET" {
            let resp = try await session.get("\(host)\(path)", query: query, headers: headers)
            return try envelope(resp.data, operation: path)
        } else {
            let bodyData = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            let resp = try await session.post("\(host)\(path)", body: bodyData, headers: headers)
            return try envelope(resp.data, operation: path)
        }
    }

    private var defaultParams: [String: String] {
        let dfid: String
        if let stored = Keychain.get(KugouKeychain.dfid), !stored.isEmpty {
            dfid = stored
        } else {
            // 设备标识首次生成后落盘复用：每请求 fresh 会让网关把登录态判成失效（152）。
            let fresh = KugouCrypto.freshDfid()
            Keychain.set(fresh, for: KugouKeychain.dfid)
            dfid = fresh
        }
        let mid = KugouCrypto.freshMid()
        var params: [String: String] = [
            "dfid": dfid, "mid": mid, "uuid": "-",
            "appid": KugouCrypto.liteAppid, "clientver": KugouCrypto.liteClientver,
            "clienttime": String(Int(Date().timeIntervalSince1970)),
        ]
        if let token = Keychain.get(KugouKeychain.token), !token.isEmpty { params["token"] = token }
        if let userid = Keychain.get(KugouKeychain.userid), !userid.isEmpty, userid != "0" { params["userid"] = userid }
        return params
    }

    private func envelope(_ data: Data, operation: String) throws -> Any {
        let root = try SourceHTTPError.jsonObject(from: data, operation: operation)
        let dict = SourceJSON.dict(root)
        let errorCode = SourceJSON.int(dict["error_code"]) ?? SourceJSON.int(dict["errcode"])
        let status = SourceJSON.int(dict["status"])
        if let errorCode, errorCode != 0, errorCode != 200 {
            if errorCode == 152 {
                throw SourceError(.authRequired, "酷狗登录态已失效（error_code=\(errorCode)）")
            }
            throw SourceError(.invalidResponse, "酷狗 \(operation) 失败（error_code=\(errorCode)）")
        }
        if let status, status == 0 {
            throw SourceError(.invalidResponse, "酷狗 \(operation) 返回 status=0")
        }
        return root
    }

    // MARK: 搜索

    public func search(keyword: String, page: Int, pagesize: Int) async throws -> Any {
        do {
            return try await gatewayRequest(
                path: "/v3/search/song", method: "GET",
                params: [
                    "keyword": keyword, "page": String(page), "pagesize": String(pagesize),
                    "iscorrection": "1", "platform": "AndroidFilter",
                ],
                body: nil, router: "complexsearch.kugou.com"
            )
        } catch {
            return try await anonymousSearch(keyword: keyword, page: page, pagesize: pagesize)
        }
    }

    /// 匿名 v2 搜索（complexsearch.kugou.com，签名对齐 kugouRequests.ts）。
    private func anonymousSearch(keyword: String, page: Int, pagesize: Int) async throws -> Any {
        let now = Date()
        let clientTimeSec = Int(now.timeIntervalSince1970)
        let mid = KugouCrypto.freshMid()
        var params: [String: String] = [
            "sorttype": "0", "keyword": keyword, "pagesize": String(pagesize),
            "page": String(page), "userid": "0", "appid": KugouCrypto.liteAppid,
            "token": "", "clienttime": String(clientTimeSec), "iscorrection": "1",
            "uuid": "-", "mid": mid, "dfid": "-", "clientver": "11070",
            "platform": "AndroidFilter",
        ]
        params["signature"] = KugouCrypto.anonymousSearchSignature(params: params, now: now)
        let resp = try await session.get("http://complexsearch.kugou.com/v2/search/song", query: params, headers: [
            "User-Agent": "Android14-1070-11070-201-0-SearchSong-wifi",
            "KG-Rec": "1", "KG-RC": "1", "x-router": "complexsearch.kugou.com",
        ])
        return try envelope(resp.data, operation: "anonymous search")
    }

    // MARK: 播放流

    public func playURL(hash: String, quality: AudioQuality, albumAudioID: String?, albumID: String?) async throws -> Any {
        let qualityParam: String
        switch quality {
        case .low128: qualityParam = "128"
        case .high320: qualityParam = "320"
        case .lossless: qualityParam = "flac"
        case .hires, .dolby: qualityParam = "super"
        }
        var params: [String: String] = [
            "hash": hash, "quality": qualityParam, "behavior": "play", "cmd": "26",
            "area_code": "1", "ssa_flag": "is_fromtrack", "version": "11430",
            "clientver": "11430", "pid": "411", "pidversion": "3001", "cdnBackup": "1",
        ]
        if let albumAudioID { params["album_audio_id"] = albumAudioID }
        if let albumID { params["album_id"] = albumID }
        return try await gatewayRequest(path: "/v5/url", method: "GET", params: params, body: nil,
                                        router: "trackercdn.kugou.com")
    }

    /// 旧版手机端 playInfo 兜底（m.kugou.com，无签名）。
    public func legacyPlayInfo(hash: String) async throws -> Any {
        try await plainRequest(host: "https://m.kugou.com", path: "/app/i/getSongInfo.php", method: "GET",
                               query: ["cmd": "playInfo", "hash": hash])
    }

    // MARK: 歌词

    public func searchLyric(hash: String, keyword: String, duration: Int, albumAudioID: String?) async throws -> Any {
        var params: [String: String] = [
            "hash": hash, "keyword": keyword, "duration": String(duration),
            "lrctxt": "1", "man": "no", "appid": "1005", "clientver": "20489",
        ]
        if let albumAudioID { params["album_audio_id"] = albumAudioID }
        return try await plainRequest(host: lyricsHost, path: "/v1/search", method: "GET", query: params)
    }

    public func lyricDownload(id: String, accessKey: String?) async throws -> Any {
        var params: [String: String] = [
            "ver": "1", "client": "android", "id": id, "fmt": "krc", "charset": "utf-8",
        ]
        if let accessKey, !accessKey.isEmpty { params["accesskey"] = accessKey }
        return try await plainRequest(host: lyricsHost, path: "/download", method: "GET", query: params)
    }

    // MARK: 歌单 / 收藏 / 推荐

    public func userPlaylists(page: Int, pagesize: Int) async throws -> Any {
        let userid = Keychain.get(KugouKeychain.userid) ?? "0"
        let token = Keychain.get(KugouKeychain.token) ?? ""
        return try await gatewayRequest(path: "/v7/get_all_list", method: "POST",
                                        params: [
                                            "userid": userid, "token": token, "total_ver": "979",
                                            "type": "2", "page": String(page), "pagesize": String(pagesize),
                                        ],
                                        body: ["userid": userid, "token": token, "total_ver": 979,
                                               "type": 2, "page": page, "pagesize": pagesize],
                                        router: "cloudlist.service.kugou.com")
    }

    public func playlistTracks(id: String, page: Int, pagesize: Int) async throws -> Any {
        try await gatewayRequest(path: "/pubsongs/v2/get_other_list_file_nofilt", method: "GET", params: [
            "global_collection_id": id, "begin_idx": String((page - 1) * pagesize),
            "pagesize": String(pagesize), "area_code": "1", "plat": "1", "type": "1",
            "mode": "1", "personal_switch": "1", "extend_fields": "abtags,hot_cmt,popularization",
        ], body: nil)
    }

    public func playlistDetail(ids: [String]) async throws -> Any {
        let userid = Keychain.get(KugouKeychain.userid) ?? "0"
        let token = Keychain.get(KugouKeychain.token) ?? ""
        let data = ids.map { ["global_collection_id": $0] }
        return try await gatewayRequest(path: "/v3/get_list_info", method: "POST",
                                        params: ["userid": userid, "token": token],
                                        body: ["data": data, "userid": userid, "token": token],
                                        router: "pubsongs.kugou.com")
    }

    public func everydayRecommend() async throws -> Any {
        try await gatewayRequest(path: "/everyday_song_recommend", method: "POST",
                                 params: ["platform": "ios"], body: nil,
                                 router: "everydayrec.service.kugou.com")
    }

    // MARK: 专辑 / 歌手（catalog@1）

    /// 专辑元信息（mobilecdn 老版公开 GET 接口）。
    public func albumInfo(albumID: String) async throws -> Any {
        try await plainRequest(host: "https://mobilecdn.kugou.com", path: "/api/v3/album/info",
                               method: "GET", query: ["albumid": albumID])
    }

    /// 专辑歌曲列表。
    public func albumSongs(albumID: String, page: Int, pagesize: Int) async throws -> Any {
        try await plainRequest(host: "https://mobilecdn.kugou.com", path: "/api/v3/album/song",
                               method: "GET", query: [
                                "albumid": albumID, "page": String(page), "pagesize": String(pagesize),
                               ])
    }

    /// 歌手元信息。
    public func artistInfo(singerID: String) async throws -> Any {
        try await plainRequest(host: "https://mobilecdn.kugou.com", path: "/api/v3/singer/info",
                               method: "GET", query: ["singerid": singerID])
    }

    /// 歌手单曲列表。
    public func artistSongs(singerID: String, page: Int, pagesize: Int) async throws -> Any {
        try await plainRequest(host: "https://mobilecdn.kugou.com", path: "/api/v3/singer/song",
                               method: "GET", query: [
                                "singerid": singerID, "page": String(page), "pagesize": String(pagesize),
                                "sorttype": "2", "version": "9108", "identity": "3", "plat": "0",
                                "area_code": "1", "with_res_tag": "1",
                               ])
    }

    // MARK: 写操作（mutations@1）

    /// 向歌单批量加歌（移植上游 `/cloudlist.service/v6/add_song`；未移植 playlist AES/RSA 包裹）。
    public func addSongs(playlistID: String, tracks: [[String: Any]]) async throws -> Any {
        let userid = Keychain.get(KugouKeychain.userid) ?? "0"
        let token = Keychain.get(KugouKeychain.token) ?? ""
        let body: [String: Any] = [
            "userid": userid, "token": token, "listid": playlistID,
            "list_ver": 0, "type": 0, "slow_upload": 1,
            "scene": "false;null", "data": tracks,
        ]
        return try await gatewayRequest(path: "/v6/add_song", method: "POST",
                                        params: ["userid": userid, "token": token],
                                        body: body, router: "cloudlist.service.kugou.com")
    }

    /// 新建 / 收藏歌单（移植上游 `/cloudlist.service/v5/add_list`）。
    public func createPlaylist(name: String) async throws -> Any {
        let userid = Keychain.get(KugouKeychain.userid) ?? "0"
        let token = Keychain.get(KugouKeychain.token) ?? ""
        let body: [String: Any] = [
            "userid": userid, "token": token, "total_ver": 0, "name": name,
            "type": 0, "source": 1, "is_pri": 0,
            "list_create_userid": userid, "list_create_listid": "", "list_create_gid": "",
            "from_shupinmv": 0,
        ]
        return try await gatewayRequest(path: "/v5/add_list", method: "POST",
                                        params: ["userid": userid, "token": token],
                                        body: body, router: "cloudlist.service.kugou.com")
    }

    // MARK: 扫码登录

    public func qrKey() async throws -> Any {
        let params: [String: String] = [
            "appid": "1001", "type": "1", "plat": "4",
            "qrcode_txt": "https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=1005&",
            "srcappid": "2919",
        ]
        return try await plainRequest(host: "https://login-user.kugou.com", path: "/v2/qrcode",
                                      method: "GET", query: params)
    }

    public func qrCheck(key: String) async throws -> Any {
        let params: [String: String] = [
            "plat": "4", "appid": "1005", "srcappid": "2919", "qrcode": key,
        ]
        return try await plainRequest(host: "https://login-user.kugou.com", path: "/v2/get_userinfo_qrcode",
                                      method: "GET", query: params)
    }
}
