import Foundation
import SwiftUI
import Combine

// MARK: - 歌词动画契约（对齐上游 visualizer/definition.ts VisualizerSharedProps）
// 六套：浮名 fume / 流光 classic / 心象 cadenza / 云阶 partita / 镜台 diorama / 时计 pendolo
// 排版、节奏、缓动、参数一律对照上游 src/components/visualizer/<代号>/ 源码复刻。

public enum VisualizerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fume, classic, cadenza, partita, diorama, pendolo
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .fume: return "浮名"
        case .classic: return "流光"
        case .cadenza: return "心象"
        case .partita: return "云阶"
        case .diorama: return "镜台"
        case .pendolo: return "时计"
        }
    }
    /// 该模式是否绘制切歌转场（对齐 followsSongHandoff）
    public var followsSongHandoff: Bool {
        switch self {
        case .fume, .classic, .cadenza, .partita: return true
        case .diorama, .pendolo: return false
        }
    }
}

/// 切歌交接（对齐 VisualizerSongHandoff）：crossfade 期间旧歌画面交棒新歌
public struct SongHandoff: Sendable {
    public var progress: Double          // 0...1
    public var seed: String
    public var songTitle: String?
    public var songArtist: String?
    public var coverUrl: String?
    public var theme: Theme
    public var lines: [LyricLine]
    public var currentTime: Double
    public var currentLineIndex: Int
    public init(progress: Double, seed: String, songTitle: String? = nil, songArtist: String? = nil,
                coverUrl: String? = nil, theme: Theme, lines: [LyricLine],
                currentTime: Double, currentLineIndex: Int) {
        self.progress = progress; self.seed = seed; self.songTitle = songTitle
        self.songArtist = songArtist; self.coverUrl = coverUrl; self.theme = theme
        self.lines = lines; self.currentTime = currentTime; self.currentLineIndex = currentLineIndex
    }
}

/// 每帧渲染输入（对齐 VisualizerSharedProps 的 iOS 等价物）。
/// renderer 用 CADisplayLink/Metal 自驱动，从 provider 拉最新值，不走 SwiftUI 每帧刷新。
public struct VisualizerInput: Sendable {
    public var currentTime: Double        // 歌词时钟（含偏移）
    public var duration: Double           // 0 = 未知
    public var currentLineIndex: Int
    public var lines: [LyricLine]
    public var theme: Theme
    public var isDaylight: Bool
    public var audioPower: Double
    public var audioBands: AudioBandsSnapshot
    public var seed: String
    public var songTitle: String?
    public var songArtist: String?
    public var songAlbum: String?
    public var coverUrl: String?
    public var songHandoff: SongHandoff?
    public var paused: Bool
    public var staticMode: Bool           // 降低动态（对齐上游 staticMode）
    public var lyricsFontScale: Double
    public var showTranslation: Bool
    public var showRomanization: Bool
    public var hideTranslationSubtitle: Bool
    public init(currentTime: Double = 0, duration: Double = 0, currentLineIndex: Int = -1,
                lines: [LyricLine] = [], theme: Theme = .fallback, isDaylight: Bool = false,
                audioPower: Double = 0, audioBands: AudioBandsSnapshot = .silent, seed: String = "",
                songTitle: String? = nil, songArtist: String? = nil, songAlbum: String? = nil,
                coverUrl: String? = nil, songHandoff: SongHandoff? = nil, paused: Bool = false,
                staticMode: Bool = false, lyricsFontScale: Double = 1,
                showTranslation: Bool = true, showRomanization: Bool = false,
                hideTranslationSubtitle: Bool = false) {
        self.currentTime = currentTime; self.duration = duration
        self.currentLineIndex = currentLineIndex; self.lines = lines
        self.theme = theme; self.isDaylight = isDaylight
        self.audioPower = audioPower; self.audioBands = audioBands; self.seed = seed
        self.songTitle = songTitle; self.songArtist = songArtist; self.songAlbum = songAlbum
        self.coverUrl = coverUrl; self.songHandoff = songHandoff; self.paused = paused
        self.staticMode = staticMode; self.lyricsFontScale = lyricsFontScale
        self.showTranslation = showTranslation; self.showRomanization = showRomanization
        self.hideTranslationSubtitle = hideTranslationSubtitle
    }
}

/// 渲染器每帧从这里拉输入（主线程读写；实现方保证轻量）
@MainActor
public protocol VisualizerInputProviding: AnyObject {
    var currentInput: VisualizerInput { get }
    /// 点击歌词行 seek（seeksOnLineClick 的模式用）
    func seekToLyric(timeSec: Double)
    /// 模式内拖拽调参回写（对齐 onVisualizerTuningChange）
    func commitTuningPatch(_ patch: [String: JSONValue], mode: VisualizerMode)
}

/// 一套歌词动画的渲染视图工厂。实现放 Folia/Visualizers/<Mode>/。
/// 返回的 UIView 自驱动渲染（CADisplayLink / MTKView），addSubview 后即播。
@MainActor
public protocol VisualizerRendering: AnyObject {
    var mode: VisualizerMode { get }
    /// 样式全局 id：内置 = mode.rawValue；模组 = "mod:<modId>:<styleId>"
    var styleID: String { get }
    /// 样式展示名（模组样式用模组自己的名字）
    var styleDisplayName: String { get }
    func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView
    /// 该模式的默认调参（对齐上游 tuning 默认值，逐字段对照源码）
    var defaultTuning: [String: JSONValue] { get }
    /// 设置面板（SwiftUI）；无面板返回 nil
    func makeSettingsPanel(tuning: TuningBinding) -> AnyView?
}

public extension VisualizerRendering {
    var styleID: String { mode.rawValue }
    var styleDisplayName: String { mode.displayName }
}

/// 调参绑定：读当前值 / 写 patch（持久化由 VisualizerTuningStore 负责）
@MainActor
public struct TuningBinding {
    public let get: () -> [String: JSONValue]
    public let patch: ([String: JSONValue]) -> Void
    public let reset: () -> Void
    public init(get: @escaping () -> [String: JSONValue],
                patch: @escaping ([String: JSONValue]) -> Void,
                reset: @escaping () -> Void) {
        self.get = get; self.patch = patch; self.reset = reset
    }
}

/// 调参持久化（对齐上游 visualizerSettingsPersistence：按模式存 JSON）
@MainActor
public final class VisualizerTuningStore: ObservableObject {
    public static let shared = VisualizerTuningStore()
    @Published public private(set) var tunings: [String: [String: JSONValue]] = [:]
    private let defaultsKey = "visualizer.tunings.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([String: [String: JSONValue]].self, from: data) {
            tunings = saved
        }
    }
    public func tuning(for mode: VisualizerMode, defaults: [String: JSONValue]) -> [String: JSONValue] {
        var merged = defaults
        if let saved = tunings[mode.rawValue] { for (k, v) in saved { merged[k] = v } }
        return merged
    }
    public func patch(_ p: [String: JSONValue], for mode: VisualizerMode) {
        var t = tunings[mode.rawValue] ?? [:]
        for (k, v) in p { t[k] = v }
        tunings[mode.rawValue] = t
        persist()
    }
    public func reset(mode: VisualizerMode) {
        tunings.removeValue(forKey: mode.rawValue)
        persist()
    }
    // 按全局样式 id（含模组样式）的等价接口
    public func tuning(forStyle id: String, defaults: [String: JSONValue]) -> [String: JSONValue] {
        var merged = defaults
        if let saved = tunings[id] { for (k, v) in saved { merged[k] = v } }
        return merged
    }
    public func patch(_ p: [String: JSONValue], forStyle id: String) {
        var t = tunings[id] ?? [:]
        for (k, v) in p { t[k] = v }
        tunings[id] = t
        persist()
    }
    public func reset(styleID: String) {
        tunings.removeValue(forKey: styleID)
        persist()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(tunings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

/// 渲染器注册表：VisualizersBootstrap 注册六套
@MainActor
public final class VisualizerRegistry: ObservableObject {
    public static let shared = VisualizerRegistry()
    @Published public private(set) var renderers: [VisualizerMode: VisualizerRendering] = [:]
    /// 模组注册的样式（styleID = "mod:<modId>:<styleId>"）
    @Published public private(set) var modRenderers: [String: VisualizerRendering] = [:]
    private init() {}
    public func register(_ r: VisualizerRendering) { renderers[r.mode] = r }
    public func registerMod(_ r: VisualizerRendering, styleID: String) {
        modRenderers[styleID] = r
        objectWillChange.send()
    }
    public func unregisterMod(styleID: String) {
        modRenderers.removeValue(forKey: styleID)
        objectWillChange.send()
    }
    public func renderer(for mode: VisualizerMode) -> VisualizerRendering? { renderers[mode] }
    /// 按全局样式 id 解析（内置 rawValue 或模组 styleID）
    public func renderer(forStyle id: String) -> VisualizerRendering? {
        if let m = VisualizerMode(rawValue: id), let r = renderers[m] { return r }
        return modRenderers[id]
    }
    /// 全部可选样式 id（内置六套在前，模组在后）
    public var allStyleIDs: [String] {
        VisualizerMode.allCases.map(\.rawValue) + modRenderers.keys.sorted()
    }
}

// MARK: - 播放页视频背景契约（对齐上游 videoLayer/ + useVideoLayerSettingsStore）

/// 显示区域：手动拖动/双指缩放定位，不自动裁切（对齐任务书第 4.7 条）
public struct VideoLayerFrame: Codable, Hashable, Sendable {
    /// 视频画面中心相对屏幕中心的归一化偏移（-1...1 乘屏幕半宽/高）
    public var centerX: Double
    public var centerY: Double
    /// 缩放：1 = 按用户 chosen fit 基准
    public var scale: Double
    /// 旋转（弧度）
    public var rotation: Double
    public init(centerX: Double = 0, centerY: Double = 0, scale: Double = 1, rotation: Double = 0) {
        self.centerX = centerX; self.centerY = centerY; self.scale = scale; self.rotation = rotation
    }
    public static let identity = VideoLayerFrame()
}

public struct VideoLayerConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// 沙盒内视频文件相对路径
    public var videoPath: String?
    public var frame: VideoLayerFrame
    public var opacity: Double
    public var muted: Bool
    public init(enabled: Bool = false, videoPath: String? = nil,
                frame: VideoLayerFrame = .identity, opacity: Double = 1, muted: Bool = true) {
        self.enabled = enabled; self.videoPath = videoPath
        self.frame = frame; self.opacity = opacity; self.muted = muted
    }
}