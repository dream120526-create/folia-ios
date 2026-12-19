import Foundation
import Combine
import Security

// MARK: - 设置中心（UserDefaults 持久化，Codable；各模块声明自己的 SettingKey）

public struct SettingKey<Value: Codable>: Hashable {
    public let name: String
    public let defaultValue: Value
    public init(_ name: String, default defaultValue: Value) {
        self.name = name; self.defaultValue = defaultValue
    }
    public static func == (l: Self, r: Self) -> Bool { l.name == r.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()
    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var cache: [String: Any] = [:]
    /// 任意 key 变更通知（设置页/服务监听）
    public let changePublisher = PassthroughSubject<String, Never>()

    private init() {}

    public func value<V: Codable>(_ key: SettingKey<V>) -> V {
        if let cached = cache[key.name] as? V { return cached }
        if let data = defaults.data(forKey: "setting.\(key.name)"),
           let decoded = try? decoder.decode(V.self, from: data) {
            cache[key.name] = decoded
            return decoded
        }
        return key.defaultValue
    }

    public func set<V: Codable>(_ key: SettingKey<V>, _ value: V) {
        cache[key.name] = value
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: "setting.\(key.name)")
        }
        changePublisher.send(key.name)
        objectWillChange.send()
    }

    public func reset<V: Codable>(_ key: SettingKey<V>) {
        cache.removeValue(forKey: key.name)
        defaults.removeObject(forKey: "setting.\(key.name)")
        changePublisher.send(key.name)
        objectWillChange.send()
    }

    /// SwiftUI Binding
    public func binding<V: Codable>(_ key: SettingKey<V>) -> Binding<V> {
        Binding(get: { self.value(key) }, set: { self.set(key, $0) })
    }
}

import SwiftUI

// MARK: - 常用设置键（跨模块共享的放这里；模块私有键放各自文件）

public enum AppSettings {
    public static let visualizerMode = SettingKey<String>("visualizer.mode", default: "classic")
    public static let audioQuality = SettingKey<String>("audio.quality", default: "320k")
    public static let crossfadeSec = SettingKey<Double>("playback.crossfadeSec", default: 0)
    public static let lyricOffsetSec = SettingKey<Double>("lyric.offsetSec", default: 0)
    public static let showTranslation = SettingKey<Bool>("lyric.showTranslation", default: true)
    public static let showRomanization = SettingKey<Bool>("lyric.showRomanization", default: false)
    public static let lyricsFontScale = SettingKey<Double>("lyric.fontScale", default: 1.0)
    public static let videoLayerGlobal = SettingKey<VideoLayerConfig>("videoLayer.global", default: VideoLayerConfig())
    /// 按歌曲保存的视频背景（key = song.uid）
    public static let videoLayerPerSong = SettingKey<[String: VideoLayerConfig]>("videoLayer.perSong", default: [:])
    public static let themeOverride = SettingKey<Theme?>("theme.override", default: nil)
    public static let syncServerURL = SettingKey<String>("sync.serverURL", default: "")
    public static let syncToken = SettingKey<String>("sync.token", default: "")
    public static let aiThemeEndpoint = SettingKey<String>("theme.aiEndpoint", default: "")
    public static let modsEnabled = SettingKey<Bool>("mods.enabled", default: true)
    public static let communityModsEnabled = SettingKey<Bool>("mods.communityEnabled", default: false)
    public static let activeSourceId = SettingKey<String>("sources.active", default: "local")
    public static let navidromeServerURL = SettingKey<String>("navidrome.serverURL", default: "")
    public static let reduceMotion = SettingKey<Bool>("motion.reduce", default: false)
    public static let daylightTheme = SettingKey<Bool>("theme.daylight", default: false)
    public static let sleepTimerMinutes = SettingKey<Int>("playback.sleepTimerMin", default: 0)
}

// MARK: - Keychain（凭据唯一容身处；禁止 UserDefaults 存 token/cookie/密码）

public enum Keychain {
    private static let service = "com.folia.player.credentials"

    public static func set(_ value: String, for key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let delStatus = SecItemDelete(query as CFDictionary)
        if delStatus != errSecSuccess && delStatus != errSecItemNotFound {
            FoliaLog.info("Keychain", "replace \(key): delete failed OSStatus \(delStatus)")
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            FoliaLog.info("Keychain", "set \(key) failed: OSStatus \(status)")
        }
    }

    public static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status != errSecSuccess {
            if status != errSecItemNotFound {
                FoliaLog.info("Keychain", "get \(key) failed: OSStatus \(status)")
            }
            return nil
        }
        guard let data = out as? Data else {
            FoliaLog.info("Keychain", "get \(key): unexpected payload type")
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            FoliaLog.info("Keychain", "delete \(key) failed: OSStatus \(status)")
        }
    }

    /// 按音源存 JSON 会话（cookie 串、token、账号信息）；编码失败记日志，避免静默丢会话。
    public static func setJSON<T: Codable>(_ value: T, for key: String) {
        do {
            let data = try JSONEncoder().encode(value)
            guard let s = String(data: data, encoding: .utf8) else {
                FoliaLog.info("Keychain", "setJSON \(key) failed: utf8 decode")
                return
            }
            set(s, for: key)
        } catch {
            FoliaLog.info("Keychain", "setJSON \(key) encode failed: \(error.localizedDescription)")
        }
    }
    public static func getJSON<T: Codable>(_ type: T.Type, for key: String) -> T? {
        guard let s = get(key), let data = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}