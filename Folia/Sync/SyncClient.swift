import Foundation

// MARK: - 同步 HTTP 客户端（对齐上游 syncClient.ts）
// 鉴权：Authorization: Bearer <token>；JSON 请求/响应；端点与 app.ts 一一对照。

public enum SyncClientError: LocalizedError {
    case invalidURL
    case http(Int, String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "同步服务器地址非法"
        case .http(let code, let msg): return "同步请求失败：\(code) \(msg)"
        case .decoding(let msg): return "同步响应解析失败：\(msg)"
        }
    }
}

final class SyncClient {
    private let baseURL: String
    private let token: String
    private let session: HTTPSession

    init(baseURL: String, token: String) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token
        self.session = HTTPPool.session("folia-sync")
    }

    // MARK: - 端点（app.ts 对照）

    /// GET /health
    func health() async throws -> [String: Any] {
        try await sendDict("GET", "/health")
    }

    /// GET /state
    func remoteState() async throws -> SyncRemoteState {
        guard let state: SyncRemoteState = try await send("GET", "/state") else {
            throw SyncClientError.decoding("state 为空")
        }
        return state
    }

    /// GET /settings
    func getSettings() async throws -> SyncedSettingsRecord? {
        try await send("GET", "/settings")
    }

    /// PUT /settings
    func putSettings(_ record: SyncedSettingsRecord) async throws {
        let body: [String: Any] = [
            "schemaVersion": record.schemaVersion,
            "updatedAt": record.updatedAt,
            "data": dataToAny(record.data)
        ]
        _ = try await sendDict("PUT", "/settings", body: body)
    }

    /// POST /themes/get
    func getThemes(fingerprints: [String]) async throws -> [SyncedThemeRecord] {
        let body: [String: Any] = ["fingerprints": fingerprints]
        let wrapper: [String: [SyncedThemeRecord]]? = try await send("POST", "/themes/get", body: body)
        return wrapper?["themes"] ?? []
    }

    /// POST /themes/put
    func putThemes(_ records: [SyncedThemeRecord]) async throws {
        // 任一记录编码失败直接抛出，不静默丢条目（localizedError 会走同步失败状态）。
        var encoded: [[String: Any]] = []
        encoded.reserveCapacity(records.count)
        for record in records {
            do {
                encoded.append(try recordToAny(record))
            } catch {
                throw SyncClientError.decoding("主题记录编码失败：\(error.localizedDescription)")
            }
        }
        let body: [String: Any] = ["themes": encoded]
        _ = try await sendDict("POST", "/themes/put", body: body)
    }

    /// POST /themes/bucket（按桶 id 批量拉取，单次最多 32 桶）
    func getThemes(bucketIds: [Int]) async throws -> [SyncedThemeRecord] {
        let body: [String: Any] = ["bucketIds": bucketIds]
        let wrapper: [String: [SyncedThemeRecord]]? = try await send("POST", "/themes/bucket", body: body)
        return wrapper?["themes"] ?? []
    }

    /// POST /themes/list（游标分页全量拉取）
    func listThemes(cursor: String?, limit: Int = 500) async throws -> (themes: [SyncedThemeRecord], cursor: String?) {
        var body: [String: Any] = ["limit": limit]
        if let cursor, !cursor.isEmpty { body["cursor"] = cursor }
        struct ListResponse: Decodable {
            let themes: [SyncedThemeRecord]
            let cursor: String?
        }
        let response: ListResponse? = try await send("POST", "/themes/list", body: body)
        return (response?.themes ?? [], response?.cursor)
    }

    /// GET /themes/manifest
    func themeManifest() async throws -> SyncThemeManifest? {
        try await send("GET", "/themes/manifest")
    }

    // MARK: - 内部传输

    private func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> T? {
        guard let url = URL(string: baseURL + path) else { throw SyncClientError.invalidURL }
        var bodyData: Data?
        if let body { bodyData = try JSONSerialization.data(withJSONObject: body) }
        do {
            let response = try await session.request(
                method, url.absoluteString,
                headers: authenticatedHeaders(), body: bodyData)
            if response.data.isEmpty { return nil }
            return try JSONDecoder().decode(T.self, from: response.data)
        } catch let error as HTTPError {
            if case .badStatus(let code, let data) = error {
                throw SyncClientError.http(code, String(data: data, encoding: .utf8) ?? "")
            }
            throw SyncClientError.http(0, error.localizedDescription)
        } catch {
            throw SyncClientError.decoding(error.localizedDescription)
        }
    }

    private func sendDict(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: baseURL + path) else { throw SyncClientError.invalidURL }
        var bodyData: Data?
        if let body { bodyData = try JSONSerialization.data(withJSONObject: body) }
        let response = try await session.request(
            method, url.absoluteString,
            headers: authenticatedHeaders(), body: bodyData)
        guard let dict = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private func authenticatedHeaders() -> [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "Accept": "application/json",
            "Content-Type": "application/json"
        ]
    }

    // MARK: - 编码桥接

    private func dataToAny(_ data: [String: JSONValue]) -> [String: Any] {
        data.mapValues { ModJSONBridge.any($0) }
    }

    private func recordToAny(_ record: SyncedThemeRecord) throws -> [String: Any] {
        let data = try JSONEncoder().encode(record)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}
