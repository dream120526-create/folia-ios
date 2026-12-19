import Foundation
import Combine

// MARK: - 同步服务（SyncServiceProviding 实现）
//
// 协议：上游 sync-server（/health /state /settings /themes/*）。
// 冲突：后写赢（按 updatedAt 时间戳，服务端仅在 incoming >= existing 时写入；客户端拉取只接受更新的记录）。
// 重试：syncNow 最多 3 次，指数退避 1s / 2s。凭据一律 Keychain；SettingsStore 仅留 URL。

@MainActor
final class SyncService: SyncServiceProviding {
    private enum SyncPhase { case idle, syncing, success, error }

    private let stateFileURL: URL
    private var localState: SyncLocalState
    private var client: SyncClient?
    private var serverURL: String = ""
    private var configured = false

    private let statusSubject = PassthroughSubject<SyncStatus, Never>()
    let statusPublisher: AnyPublisher<SyncStatus, Never>
    private(set) var status = SyncStatus()

    /// 本地主题缓存（fingerprint → record）
    private(set) var themes: [String: SyncedThemeRecord] = [:]
    /// 本地外观设置快照
    private(set) var settings: [String: JSONValue] = [:]
    let themesPublisher = PassthroughSubject<[String: SyncedThemeRecord], Never>()

    private static let dateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        return f
    }()

    init() {
        let dir = AppPaths.applicationSupport
        self.statusPublisher = statusSubject.eraseToAnyPublisher()
        self.stateFileURL = dir.appendingPathComponent("sync-state.json")
        if let data = try? Data(contentsOf: stateFileURL),
           let state = try? JSONDecoder().decode(SyncLocalState.self, from: data) {
            self.localState = state
        } else {
            self.localState = SyncLocalState(lastSettingsUpdatedAt: nil, themes: [:])
        }
        self.themes = localState.themes
        migrateLegacyToken()
        serverURL = SettingsStore.shared.value(AppSettings.syncServerURL)
        configured = !serverURL.isEmpty && Keychain.get("sync.token") != nil
        if configured { rebuildClient() }
    }

    // MARK: - 协议

    func configure(serverURL: String, token: String) {
        SettingsStore.shared.set(AppSettings.syncServerURL, serverURL)
        Keychain.set(token, for: "sync.token")
        self.serverURL = serverURL
        self.configured = !serverURL.isEmpty && !token.isEmpty
        if configured { rebuildClient() }
    }

    func disconnect() {
        client = nil
        configured = false
        Keychain.delete("sync.token")
        SettingsStore.shared.reset(AppSettings.syncServerURL)
        status = SyncStatus(connected: false, lastSyncAt: nil, message: "已断开")
        statusSubject.send(status)
    }

    func syncNow() async {
        guard configured, let client else {
            status = SyncStatus(connected: false, message: "未配置同步服务器")
            statusSubject.send(status)
            return
        }
        status = SyncStatus(connected: true, lastSyncAt: status.lastSyncAt, message: "同步中…")
        statusSubject.send(status)

        var lastError: Error?
        for attempt in 0..<3 {
            do {
                try await performSync(client: client)
                status = SyncStatus(connected: true, lastSyncAt: Date(), message: "同步完成")
                statusSubject.send(status)
                persist()
                return
            } catch {
                lastError = error
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: UInt64(1 << (attempt + 1)) * 1_000_000_000)
                }
            }
        }
        status = SyncStatus(connected: false, lastSyncAt: status.lastSyncAt,
                            message: lastError?.localizedDescription ?? "同步失败")
        statusSubject.send(status)
    }

    // MARK: - 内部同步流程

    private func performSync(client: SyncClient) async throws {
        _ = try await client.health()
        let remoteState = try await client.remoteState()

        // 1. 外观设置：仅接受更新的记录（LWW 时间戳）
        if let remote = try await client.getSettings() {
            if isNewer(remote.updatedAt, than: localState.lastSettingsUpdatedAt) {
                applySettings(remote)
                localState.lastSettingsUpdatedAt = remote.updatedAt
            }
        }

        // 2. 主题：按清单桶批量拉取（/themes/bucket，单次最多 32 桶），再按指纹补缺
        let manifest = try? await client.themeManifest()
        let bucketIds = (manifest?.buckets ?? []).map(\.bucketId)
        for chunk in strideBatches(bucketIds, size: 32) {
            let remoteThemes = try await client.getThemes(bucketIds: chunk)
            applyThemes(remoteThemes)
        }
        let fingerprints = Array(themes.keys)
        if !fingerprints.isEmpty {
            let remoteThemes = try await client.getThemes(fingerprints: fingerprints)
            applyThemes(remoteThemes)
        }

        // 3. 推送本地缺失主题
        let localRecords = Array(themes.values)
        if !localRecords.isEmpty {
            try await client.putThemes(localRecords)
        }

        // 4. 推送本地外观设置（本地时间戳取胜由服务端 LWW 裁决）
        try await pushSettings(client: client)

        persist()
        _ = remoteState
    }

    /// 应用远端设置到本地设置仓库（已知键按类型回写）
    func applySettings(_ record: SyncedSettingsRecord) {
        let store = SettingsStore.shared
        for (key, value) in record.data {
            switch key {
            case "visualizerMode":
                if let v = value.stringValue { store.set(AppSettings.visualizerMode, v) }
            case "showSubtitleTranslation":
                if let v = value.boolValue { store.set(AppSettings.showTranslation, v) }
            case "showRomanization":
                if let v = value.boolValue { store.set(AppSettings.showRomanization, v) }
            case "lyricsFontScale":
                if let v = value.doubleValue { store.set(AppSettings.lyricsFontScale, v) }
            case "daylightTheme":
                if let v = value.boolValue { store.set(AppSettings.daylightTheme, v) }
            case "reduceMotion":
                if let v = value.boolValue { store.set(AppSettings.reduceMotion, v) }
            default: break
            }
        }
        settings = record.data
    }

    func applyThemes(_ records: [SyncedThemeRecord]) {
        for record in records {
            // LWW：仅接受时间戳更新于本地的记录
            guard let existing = themes[record.fingerprint],
                  !isNewer(record.updatedAt, than: existing.updatedAt) else {
                themes[record.fingerprint] = record
                continue
            }
        }
        localState.themes = themes
        themesPublisher.send(themes)
    }

    private func strideBatches<T>(_ array: [T], size: Int) -> [[T]] {
        guard size > 0 else { return [array] }
        return stride(from: 0, to: array.count, by: size).map {
            Array(array[$0..<min($0 + size, array.count)])
        }
    }

    func pushSettings(client: SyncClient? = nil) async throws {
        guard let client = client ?? self.client else { return }
        let snapshot = snapshotSettings()
        let record = SyncedSettingsRecord(
            schemaVersion: 1,
            updatedAt: Self.dateFormatter.string(from: Date()),
            data: snapshot)
        try await client.putSettings(record)
        settings = snapshot
        localState.lastSettingsUpdatedAt = record.updatedAt
    }

    func pushThemes() async throws {
        guard let client else { return }
        try await client.putThemes(Array(themes.values))
    }

    /// 测试连接（配置页“测试连接”）
    func testConnection() async throws -> Bool {
        guard configured, let client else { throw SyncClientError.invalidURL }
        let health = try await client.health()
        return (health["ok"] as? Bool) == true
    }

    // MARK: - 快照 / 冲突裁决

    private func snapshotSettings() -> [String: JSONValue] {
        let store = SettingsStore.shared
        var out: [String: JSONValue] = [:]
        out["visualizerMode"] = .string(store.value(AppSettings.visualizerMode))
        out["showSubtitleTranslation"] = .bool(store.value(AppSettings.showTranslation))
        out["showRomanization"] = .bool(store.value(AppSettings.showRomanization))
        out["lyricsFontScale"] = .number(store.value(AppSettings.lyricsFontScale))
        out["daylightTheme"] = .bool(store.value(AppSettings.daylightTheme))
        out["reduceMotion"] = .bool(store.value(AppSettings.reduceMotion))
        return out
    }

    /// LWW：remote 时间戳是否更新于本地
    private func isNewer(_ remote: String, than local: String?) -> Bool {
        // 远端时间戳非法/损坏时保守拒绝（不让脏数据覆盖本地）；本地缺失或不可解析时才接受远端。
        guard let r = Self.dateFormatter.date(from: remote) else { return false }
        guard let local else { return true }
        guard let l = Self.dateFormatter.date(from: local) else { return true }
        return r > l
    }

    // MARK: - 持久化 / 迁移

    private func rebuildClient() {
        guard let token = Keychain.get("sync.token") else { return }
        client = SyncClient(baseURL: serverURL, token: token)
    }

    private func migrateLegacyToken() {
        // 契约键 AppSettings.syncToken 历史上可能存明文；迁移到 Keychain 后清除明文。
        let legacy = SettingsStore.shared.value(AppSettings.syncToken)
        guard !legacy.isEmpty else { return }
        Keychain.set(legacy, for: "sync.token")
        SettingsStore.shared.reset(AppSettings.syncToken)
    }

    private func persist() {
        localState.themes = themes
        if let data = try? JSONEncoder().encode(localState) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }
}
