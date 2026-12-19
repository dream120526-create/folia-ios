import Foundation

/// Spotify 内部 JSON 取值辅助。
enum SpotifyJSON {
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
    static func bool(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        return nil
    }
}

/// Spotify 客户端：OAuth PKCE 换票/续期、pathfinder v2 持久化查询、spclient 读取。
/// 公开 Web API 对该登录一律 429，本客户端不调用 `api.spotify.com`。
final class SpotifyClient {
    private let session: HTTPSession
    private let refreshLock = NSLock()
    private var refreshInFlight: Task<SpotifySession, Error>?

    init(session: HTTPSession = HTTPSession(name: "spotify")) {
        self.session = session
    }

    /// 退出登录时清掉 Spotify HTTP Cookie 罐。
    func clearSession() {
        session.clearCookies()
    }

    // MARK: 授权

    func authorizeURL(state: String, verifier: String) -> URL? {
        let challenge = SpotifyPKCE.challenge(verifier: verifier)
        var comps = URLComponents(string: SpotifyConstants.authorizeURL)
        comps?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: SpotifyConstants.clientId),
            URLQueryItem(name: "redirect_uri", value: SpotifyConstants.redirectURI),
            URLQueryItem(name: "scope", value: SpotifyConstants.scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
        ]
        return comps?.url
    }

    /// 用授权码换 token；invalid_grant（被撤销或过了六个月）清登录并报 authRequired。
    /// 换票成功后回填已存的账户/套餐结论并落 Keychain。
    func exchange(code: String, verifier: String) async throws -> SpotifySession {
        let form: [String: String] = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": SpotifyConstants.redirectURI,
            "client_id": SpotifyConstants.clientId,
            "code_verifier": verifier,
        ]
        return try await tokenRequest(form: form, keptRefreshToken: nil)
    }

    /// 刷新 token；刷新 token 未变则沿用旧值。续期结果落 Keychain。
    /// 并发 single-flight：刷新令牌会轮换，两个请求同时拿旧 RT 去换票会触发 invalid_grant 清会话，
    /// 所以同一时刻只允许一个续期任务在途，其余调用等待同一个结果。
    func refresh() async throws -> SpotifySession {
        let task: Task<SpotifySession, Error> = {
            refreshLock.lock()
            defer { refreshLock.unlock() }
            if let existing = refreshInFlight { return existing }
            let created = Task<SpotifySession, Error> { [weak self] in
                guard let self else {
                    throw SourceError(.authRequired, "Spotify 登录态缺失", httpStatus: 401)
                }
                defer {
                    self.refreshLock.lock()
                    self.refreshInFlight = nil
                    self.refreshLock.unlock()
                }
                return try await self.performRefresh()
            }
            refreshInFlight = created
            return created
        }()
        return try await task.value
    }

    private func performRefresh() async throws -> SpotifySession {
        guard let kept = SpotifySession.load(), !kept.refreshToken.isEmpty else {
            throw SourceError(.authRequired, "Spotify 登录态缺失", httpStatus: 401)
        }
        let form: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": kept.refreshToken,
            "client_id": SpotifyConstants.clientId,
        ]
        return try await tokenRequest(form: form, keptRefreshToken: kept.refreshToken)
    }

    private func tokenRequest(form: [String: String], keptRefreshToken: String?) async throws -> SpotifySession {
        let response: HTTPResponse
        do {
            response = try await session.postForm(SpotifyConstants.tokenURL, form: form)
        } catch {
            throw Self.mapHTTPError(error, operation: "Spotify 令牌")
        }
        let json: [String: Any]
        do { json = try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "Spotify token 响应解析失败") }

        if let error = SpotifyJSON.string(json["error"]).nilIfEmpty {
            if error == "invalid_grant" {
                SpotifySession.clear()
                throw SourceError(.authRequired, "Spotify 授权已失效", httpStatus: 401)
            }
            throw SourceError(.invalidResponse, "Spotify 授权失败: \(error)")
        }
        let accessToken = SpotifyJSON.string(json["access_token"])
        let refreshToken = SpotifyJSON.string(json["refresh_token"]).isEmpty
            ? keptRefreshToken ?? "" : SpotifyJSON.string(json["refresh_token"])
        let expiresIn = SpotifyJSON.int(json["expires_in"]) ?? 3600
        guard !accessToken.isEmpty, !refreshToken.isEmpty else {
            throw SourceError(.invalidResponse, "Spotify 未签发令牌")
        }
        // 续期不丢已读账户与套餐结论；套餐读失败时沿用已存值，不把付费账号记成免费。
        let prior = SpotifySession.load()
        let renewed = SpotifySession(
            accessToken: accessToken, refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(max(60, expiresIn))),
            account: prior?.account, premium: prior?.premium, planKnown: prior?.planKnown ?? false)
        renewed.save()
        return renewed
    }

    // MARK: 令牌取用

    /// 取未过期令牌；临期先续期。`fresh` 时强制续期一次。
    func validToken(fresh: Bool = false) async throws -> String {
        guard let stored = SpotifySession.load() else {
            throw SourceError(.authRequired, "未登录 Spotify", httpStatus: 401)
        }
        if fresh || stored.isExpiring {
            let renewed = try await refresh()
            return renewed.accessToken
        }
        return stored.accessToken
    }

    // MARK: pathfinder v2 持久化查询

    /// 发一个命名查询；`data` 缺失抛 invalidResponse；errors 非空记录后仍按 data 答复。
    @discardableResult
    func query(name: String, variables: [String: Any] = [:]) async throws -> [String: Any] {
        guard let hash = SpotifyConstants.queries[name] else {
            throw SourceError(.invalidResponse, "未登记的 Spotify 查询: \(name)")
        }
        let variablesData: Data
        do {
            variablesData = try JSONSerialization.data(withJSONObject: variables)
            guard variablesData.count <= SpotifyConstants.maxVariablesLength else {
                throw SourceError(.invalidResponse, "Spotify 查询变量过长")
            }
        } catch {
            throw SourceError(.invalidResponse, "Spotify 查询变量序列化失败")
        }
        let body: [String: Any] = [
            "variables": variables,
            "operationName": name,
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]],
        ]
        let answer = try await postJSON(SpotifyConstants.queryURL, body: body)
        let errors = SpotifyJSON.array(answer["errors"])
        let data = SpotifyJSON.object(answer["data"])
        if errors.isEmpty, data.isEmpty {
            throw SourceError(.invalidResponse, "Spotify 未答复查询: \(name)")
        }
        return data
    }

    /// 发一个改动；只有 Spotify 无错误且给出结果才算成功（拒绝的改动 200 旁边带空 data）。
    func change(name: String, variables: [String: Any]) async throws {
        guard let hash = SpotifyConstants.changes[name] else {
            throw SourceError(.invalidResponse, "未登记的 Spotify 改动: \(name)")
        }
        let body: [String: Any] = [
            "variables": variables,
            "operationName": name,
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]],
        ]
        let answer = try await postJSON(SpotifyConstants.queryURL, body: body)
        let refused = !SpotifyJSON.array(answer["errors"]).isEmpty
        let data = SpotifyJSON.object(answer["data"])
        let results = Array(data.values)
        if refused || results.isEmpty || results.contains(where: { ($0 as? NSNull) != nil }) {
            throw SourceError(.notAvailable, "Spotify 拒绝了改动: \(name)")
        }
    }

    private func postJSON(_ url: String, body: [String: Any]) async throws -> [String: Any] {
        let token = try await validToken()
        let headers: [String: String] = [
            "Authorization": "Bearer \(token)",
            "Content-Type": "application/json",
            "Accept": "application/json",
        ]
        let response: HTTPResponse
        do {
            response = try await session.postJSON(url, json: body, headers: headers)
        } catch {
            // 401 续期后重试一次（对齐 bridge call：401 用新令牌重发）。
            if let http = error as? HTTPError, case .badStatus(401, _) = http {
                do {
                    let renewed = try await validToken(fresh: true)
                    response = try await session.postJSON(url, json: body, headers: headers.merging(
                        ["Authorization": "Bearer \(renewed)"], uniquingKeysWith: { $1 }))
                } catch { throw Self.mapHTTPError(error, operation: "Spotify 查询") }
            } else {
                throw Self.mapHTTPError(error, operation: "Spotify 查询")
            }
        }
        do { return try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "Spotify 响应解析失败") }
    }

    // MARK: spclient 读取

    /// GET spclient 路径；`absent` 为 404 时返回 nil。
    func spclientGET(_ path: String, headers: [String: String] = [:], absent: Bool = false) async throws -> [String: Any]? {
        let token = try await validToken()
        let url = SpotifyConstants.spclientURL + path
        let base: [String: String] = [
            "Authorization": "Bearer \(token)",
            "Accept": "application/json",
        ].merging(headers, uniquingKeysWith: { $1 })
        let response: HTTPResponse
        do {
            response = try await session.get(url, headers: base)
        } catch {
            if let http = error as? HTTPError, case .badStatus(401, _) = http {
                do {
                    let renewed = try await validToken(fresh: true)
                    response = try await session.get(url, headers: base.merging(
                        ["Authorization": "Bearer \(renewed)"], uniquingKeysWith: { $1 }))
                } catch { throw Self.mapHTTPError(error, operation: "Spotify 读取") }
            } else {
                if absent, let http = error as? HTTPError, case .badStatus(404, _) = http { return nil }
                throw Self.mapHTTPError(error, operation: "Spotify 读取")
            }
        }
        do { return try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "Spotify 响应解析失败") }
    }

    /// POST spclient 路径（新建歌单等）。
    func spclientPOST(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        let token = try await validToken()
        let headers: [String: String] = [
            "Authorization": "Bearer \(token)",
            "Content-Type": "application/json",
            "Accept": "application/json",
        ]
        let response: HTTPResponse
        do {
            response = try await session.postJSON(SpotifyConstants.spclientURL + path, json: body, headers: headers)
        } catch {
            if let http = error as? HTTPError, case .badStatus(401, _) = http {
                do {
                    let renewed = try await validToken(fresh: true)
                    response = try await session.postJSON(SpotifyConstants.spclientURL + path, json: body, headers: headers.merging(
                        ["Authorization": "Bearer \(renewed)"], uniquingKeysWith: { $1 }))
                } catch { throw Self.mapHTTPError(error, operation: "Spotify 写入") }
            } else {
                throw Self.mapHTTPError(error, operation: "Spotify 写入")
            }
        }
        do { return try response.json() as? [String: Any] ?? [:] }
        catch { throw SourceError(.invalidResponse, "Spotify 响应解析失败") }
    }

    // MARK: 账号 / 套餐

    /// 读账号资料与套餐：profileAttributes 查询 + spclient product_state。
    /// 套餐读失败时 `premium == nil`、`planKnown == false`（沿用已存值，不判免费）。
    /// 读到的账户/套餐结论落 Keychain。
    func readAccount(token: String) async throws -> (account: UserAccount, premium: Bool?, planKnown: Bool) {
        let profile = try await queryWithToken(name: "profileAttributes", variables: [:], token: token)
        let me = SpotifyJSON.object(SpotifyJSON.object(profile["me"])["profile"])
        let username = SpotifyJSON.string(me["username"])
        guard !username.isEmpty else {
            throw SourceError(.invalidResponse, "Spotify 未命名账号")
        }
        let pictures = SpotifyJSON.array(SpotifyJSON.object(me["avatar"])["sources"])
        let largest: Any? = pictures.reduce(nil as Any?) { (best: Any?, source: Any) in
            let w = SpotifyJSON.int(SpotifyJSON.object(source)["width"]) ?? 0
            let bw = best.flatMap { SpotifyJSON.int(SpotifyJSON.object($0)["width"]) } ?? 0
            return best == nil || w > bw ? source : best
        }
        let avatar = largest.flatMap { SpotifyJSON.string(SpotifyJSON.object($0)["url"]) } ?? ""
        let name = SpotifyJSON.string(me["name"]).isEmpty ? "Spotify" : SpotifyJSON.string(me["name"])
        let account = UserAccount(id: Self.publicAccountId(username), nickname: name, avatarUrl: avatar.isEmpty ? nil : avatar)

        // product_state 失败不致命：套餐标记为未知。
        let state = try? await spclientProductState(token: token)
        let premium: Bool? = state.map { $0.catalogue == "premium" || $0.product == "premium" }
        let planKnown = state != nil

        var stored = SpotifySession.load()
        stored?.account = account
        stored?.premium = premium
        stored?.planKnown = planKnown
        stored?.save()
        return (account, premium, planKnown)
    }

    /// 重新读一次账号/套餐；失败不抛出（沿用已存值）。对齐上游 refreshAccount 的容错口径。
    func refreshAccount() async {
        guard let token = try? await validToken() else { return }
        _ = try? await readAccount(token: token)
    }

    private func queryWithToken(name: String, variables: [String: Any], token: String) async throws -> [String: Any] {
        guard let hash = SpotifyConstants.queries[name] else {
            throw SourceError(.invalidResponse, "未登记的 Spotify 查询: \(name)")
        }
        let body: [String: Any] = [
            "variables": variables,
            "operationName": name,
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]],
        ]
        let response: HTTPResponse
        do {
            response = try await session.postJSON(SpotifyConstants.queryURL, json: body, headers: [
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json",
                "Accept": "application/json",
            ])
        } catch {
            throw Self.mapHTTPError(error, operation: "Spotify 查询")
        }
        let answer = try response.json() as? [String: Any] ?? [:]
        let data = SpotifyJSON.object(answer["data"])
        if data.isEmpty {
            throw SourceError(.invalidResponse, "Spotify 未答复查询: \(name)")
        }
        return data
    }

    private func spclientProductState(token: String) async throws -> (catalogue: String, product: String)? {
        let answer = try await spclientGET("/melody/v1/product_state?market=from_token", absent: true)
        guard let answer else { return nil }
        return (SpotifyJSON.string(answer["catalogue"]), SpotifyJSON.string(answer["product"]))
    }

    /// 账号 id：sha256(`folia-spotify:<username>`) 前 24 位（对齐上游 publicAccountId）。
    static func publicAccountId(_ username: String) -> String {
        let digest = SourceCrypto.sha256Hex("folia-spotify:\(username)")
        return String(digest.prefix(24))
    }

    // MARK: 错误映射

    static func mapHTTPError(_ error: Error, operation: String) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let se = error as? SourceError { return se }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                switch status {
                case 401: return SourceError(.authRequired, "\(operation): 登录态已失效", httpStatus: status)
                case 403: return SourceError(.notAvailable, "\(operation): 权益或地区受限", httpStatus: status)
                case 404: return SourceError(.notAvailable, "\(operation): 资源不存在", httpStatus: status)
                case 429: return SourceError(.rateLimited, "\(operation): 触发限流", httpStatus: status)
                case 500...599: return SourceError(.network, "\(operation): 服务暂不可用", httpStatus: status)
                default: return SourceError(.invalidResponse, "\(operation): HTTP \(status)", httpStatus: status)
                }
            case .transport(let underlying):
                return SourceError.transport(underlying, message: "\(operation): 网络错误：\(underlying.localizedDescription)")
            case .invalidURL(let url): return SourceError(.invalidResponse, "\(operation): 地址无效：\(url)")
            }
        }
        return SourceError(.unknown, error.localizedDescription)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
