import Foundation

// MARK: - 同步协议数据模型（对齐上游 sync-server/src/app.ts + src/services/sync/syncTypes.ts）

/// 外观/设置同步记录：schemaVersion=1，updatedAt 为 ISO8601，data 为可编码外观配置。
public struct SyncedSettingsRecord: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var updatedAt: String
    public var data: [String: JSONValue]

    public init(schemaVersion: Int = 1, updatedAt: String, data: [String: JSONValue]) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.data = data
    }
}

/// 双端主题（对齐上游 DualTheme：light + dark）。
public struct SyncedDualTheme: Codable, Hashable, Sendable {
    public var light: Theme
    public var dark: Theme

    public init(light: Theme, dark: Theme) {
        self.light = light
        self.dark = dark
    }
}

/// 主题同步记录：fingerprint 为歌曲指纹，theme 为双端主题（light/dark）。
public struct SyncedThemeRecord: Codable, Hashable, Sendable {
    public var fingerprint: String
    public var theme: SyncedDualTheme
    public var updatedAt: String
    public var source: String   // manual | auto | fallback | edited

    public init(fingerprint: String, theme: SyncedDualTheme, updatedAt: String, source: String) {
        self.fingerprint = fingerprint
        self.theme = theme
        self.updatedAt = updatedAt
        self.source = source
    }
}

/// GET /state 远端状态
public struct SyncRemoteState: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var settingsUpdatedAt: String?
    public var themesUpdatedAt: String?
    public var themeCount: Int

    enum CodingKeys: String, CodingKey {
        case schemaVersion, settingsUpdatedAt, themesUpdatedAt, themeCount
    }
}

/// GET /themes/manifest 桶摘要
public struct SyncThemeBucket: Codable, Hashable, Sendable {
    public var bucketId: Int
    public var count: Int
    public var hash: String
    public var updatedAt: String?
}

public struct SyncThemeManifest: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var bucketCount: Int
    public var buckets: [SyncThemeBucket]
}

/// 同步本地持久化状态（时间戳与主题缓存）
struct SyncLocalState: Codable, Hashable, Sendable {
    var lastSettingsUpdatedAt: String?
    var themes: [String: SyncedThemeRecord]
}
