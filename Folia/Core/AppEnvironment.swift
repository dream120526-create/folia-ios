import Foundation
import Combine
import SwiftUI

// MARK: - 模组运行时契约（Mods/ 实现：JavaScriptCore 跑纯 JS 模组）
// 对齐上游 Folium 2：mod.json 清单、client 入口、能力注册（歌词动画/背景/图层/命令/音源）。
// 文件与 ffmpeg 走桥接层；依赖 Node 子进程的模组明确不支持（文档豁免）。

public struct ModManifest: Codable, Hashable, Sendable {
    public var folium: Int?
    public var id: String
    public var name: String
    public var version: String
    public var author: String?
    public var description: String?
    public var client: String?
    public var main: String?          // Node 入口：iOS 不支持，标记豁免
    public var permissions: [String]?
    public var sources: [ModSourceDecl]?

    public struct ModSourceDecl: Codable, Hashable, Sendable {
        public var id: String
        public var requires: [String]?
    }
}

public enum ModKind: String, Codable, Sendable {
    case visualizer, background, layer, command, source, other
}

public struct InstalledMod: Identifiable, Hashable, Sendable {
    public var manifest: ModManifest
    public var directoryPath: String
    public var enabled: Bool
    public var kinds: [ModKind]
    /// 依赖 Node 子进程 → iOS 不可用（豁免清单里列出原因）
    public var unsupportedReason: String?
    public var id: String { manifest.id }
    public init(manifest: ModManifest, directoryPath: String, enabled: Bool,
                kinds: [ModKind], unsupportedReason: String? = nil) {
        self.manifest = manifest; self.directoryPath = directoryPath
        self.enabled = enabled; self.kinds = kinds; self.unsupportedReason = unsupportedReason
    }
}

@MainActor
public protocol ModRuntimeProviding: AnyObject {
    var modsPublisher: AnyPublisher<[InstalledMod], Never> { get }
    var mods: [InstalledMod] { get }
    /// 从 zip 安装（拖入/文件选择）；返回装好的模组
    func install(zipURL: URL) async throws -> InstalledMod
    func setEnabled(_ id: String, _ enabled: Bool)
    func uninstall(_ id: String) throws
    /// 模组注册的歌词动画渲染器（mode id = "mod:<modId>:<styleId>"）
    func modVisualizerRenderer(id: String) -> VisualizerRendering?
    /// 模组注册的命令（命令面板用）
    func modCommands() -> [ModCommand]
}

public struct ModCommand: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var keywords: [String]
    public init(id: String, title: String, keywords: [String] = []) {
        self.id = id; self.title = title; self.keywords = keywords
    }
}

// MARK: - 同步服务契约（Sync/ 实现：上游 sync-server 协议，外观/主题同步）

public struct SyncStatus: Hashable, Sendable {
    public var connected: Bool
    public var lastSyncAt: Date?
    public var message: String?
    public init(connected: Bool = false, lastSyncAt: Date? = nil, message: String? = nil) {
        self.connected = connected; self.lastSyncAt = lastSyncAt; self.message = message
    }
}

@MainActor
public protocol SyncServiceProviding: AnyObject {
    var statusPublisher: AnyPublisher<SyncStatus, Never> { get }
    var status: SyncStatus { get }
    func configure(serverURL: String, token: String)
    func syncNow() async
    func disconnect()
}

// MARK: - 应用环境（依赖容器；各模块 Bootstrap 在 App 启动时装配）

@MainActor
public final class AppEnvironment: ObservableObject {
    public static let shared = AppEnvironment()

    public let settings = SettingsStore.shared
    public let sources = SourceRegistry.shared
    public let tunings = VisualizerTuningStore.shared
    public let visualizers = VisualizerRegistry.shared

    /// Playback/ 装配
    public var playback: PlaybackControlling?
    public var analysis: AudioAnalysisProviding?
    /// Lyrics/ 装配
    public var lyrics: LyricProviding?
    /// Theme/ 装配
    public var themes: ThemeProviding?
    /// Mods/ 装配
    public var modRuntime: ModRuntimeProviding?
    /// Sync/ 装配
    public var sync: SyncServiceProviding?

    @Published public var ready = false

    private init() {}
}

// MARK: - 全局工具

public enum FoliaLog {
    nonisolated(unsafe) private static let queue = DispatchQueue(label: "folia.log")
    nonisolated(unsafe) private static var lines: [String] = []
    public static func info(_ tag: String, _ message: String) {
        queue.async {
            let line = "[\(Date())] [\(tag)] \(message)"
            lines.append(line)
            if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
            #if DEBUG
            // NSLog 直接写 stderr，不会像 print 那样在进程崩溃时丢失缓冲区，XCTest 诊断日志可读。
            NSLog("%@", line)
            #endif
        }
    }
    public static func recent() -> [String] {
        queue.sync { lines }
    }
}

/// CSS 颜色串 → SwiftUI Color（Theme 的颜色是上游 CSS 写法）
public extension Color {
    init(css: String) {
        var s = css.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("#") {
            s.removeFirst()
            if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
            if s.count == 6 { s += "ff" }
            if s.count == 8, let v = UInt32(s, radix: 16) {
                self.init(.sRGB,
                          red: Double((v >> 24) & 0xFF) / 255,
                          green: Double((v >> 16) & 0xFF) / 255,
                          blue: Double((v >> 8) & 0xFF) / 255,
                          opacity: Double(v & 0xFF) / 255)
                return
            }
        } else if s.hasPrefix("rgb") {
            let nums = s.components(separatedBy: CharacterSet(charactersIn: "rgba(),% "))
                .compactMap { Double($0) }
            if nums.count >= 3 {
                self.init(.sRGB, red: nums[0] / 255, green: nums[1] / 255,
                          blue: nums[2] / 255, opacity: nums.count > 3 ? nums[3] : 1)
                return
            }
        }
        self = .white
    }
}