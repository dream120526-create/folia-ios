import Foundation
import AVFoundation

// MARK: - 播放源解析
// 本地文件：直接定位沙盒内路径；远程流：经 SourceRegistry 取 AudioStream，
// 过期流重新向音源取；装配 AVURLAsset 选项（UA / Cookie / Referer 等请求头）。

/// 解析后的待播项。
public struct ResolvedPlaybackItem {
    public enum SourceKind {
        case localFile
        case remoteStream
    }
    public let kind: SourceKind
    /// 本地文件 URL（kind == .localFile）。
    public let localFileURL: URL?
    /// 远程资产（kind == .remoteStream）。
    public let remoteAsset: AVURLAsset?
    /// 原始流描述（过期时间、mime 等）。
    public let stream: AudioStream?
    /// 已知时长（秒）；未知为 nil，由解码器补齐。
    public let durationHint: Double?
    /// 自定义 scheme 的资源加载代理（仅 Spotify 曲目；由引擎/Deck 持有保活）。
    public let resourceLoaderDelegate: AnyObject?

    public init(kind: SourceKind, localFileURL: URL?, remoteAsset: AVURLAsset?,
                stream: AudioStream?, durationHint: Double?,
                resourceLoaderDelegate: AnyObject? = nil) {
        self.kind = kind
        self.localFileURL = localFileURL
        self.remoteAsset = remoteAsset
        self.stream = stream
        self.durationHint = durationHint
        self.resourceLoaderDelegate = resourceLoaderDelegate
    }
}

public enum AudioStreamResolver {

    /// AVURLAsset 未文档化的通用请求头键（Apple 公开选项仅 UA / Cookie / MIME 等少数）。
    /// 决议与依据见 docs/reports/playback.md。
    static let privateHeaderFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    /// 解析歌曲播放项。
    /// - Parameters:
    ///   - song: 目标歌曲
    ///   - quality: 首选音质（音源内部回退）
    ///   - sourceRegistry: 音源注册表（测试可注入）
    @MainActor
    public static func resolve(
        song: Song,
        quality: AudioQuality,
        sourceRegistry: SourceRegistry = .shared
    ) async throws -> ResolvedPlaybackItem {

        // 本地文件：source == "local" 且带 localPath。
        if song.source == "local", let localPath = song.localPath, !localPath.isEmpty {
            let url = localFileURL(from: localPath)
            return ResolvedPlaybackItem(
                kind: .localFile,
                localFileURL: url,
                remoteAsset: nil,
                stream: nil,
                durationHint: song.durationSec
            )
        }

        guard let source = sourceRegistry.activeSource(song.source) else {
            throw SourceError(.notAvailable, "音源 \(song.source) 未启用或未注册")
        }

        let stream = try await source.audioStream(for: song, quality: quality)
        // 过期则重新取一次（调用方重试时仍走这里，音源内部刷新签名）。
        let active = (stream.expiresAt.map { $0 <= Date() } ?? false)
            ? try await source.audioStream(for: song, quality: quality)
            : stream

        let (asset, delegate) = Self.makeAsset(for: active)
        return ResolvedPlaybackItem(
            kind: .remoteStream,
            localFileURL: nil,
            remoteAsset: asset,
            stream: active,
            durationHint: song.durationSec,
            resourceLoaderDelegate: delegate
        )
    }

    /// 按 scheme 装配资产；Spotify 自定义 scheme 挂资源加载代理并返回引用保活。
    private static func makeAsset(for stream: AudioStream) -> (AVURLAsset, AnyObject?) {
        let asset = AVURLAsset(url: stream.url, options: assetOptions(for: stream))
        guard stream.url.scheme == "folia-spotify" else { return (asset, nil) }
        let delegate = SpotifyResourceLoaderDelegate()
        asset.resourceLoader.setDelegate(delegate, queue: nil)
        return (asset, delegate)
    }

    /// 本地路径 → 文件 URL：绝对路径直接用，相对路径挂到 LocalMusic 目录。
    static func localFileURL(from localPath: String) -> URL {
        if localPath.hasPrefix("/") || localPath.hasPrefix("file://") {
            return URL(fileURLWithPath: localPath)
        }
        return AppPaths.localMusic.appendingPathComponent(localPath)
    }

    /// 装配 AVURLAsset 初始化选项。
    static func assetOptions(for stream: AudioStream) -> [String: Any] {
        var options: [String: Any] = [:]
        let headers = stream.headers ?? [:]
        var rest: [String: String] = [:]

        for (key, value) in headers {
            switch key.lowercased() {
            case "user-agent":
                options[AVURLAssetHTTPUserAgentKey] = value
            case "cookie":
                // 公开键：Cookie 数组；解析失败时随 rest 走私有键兜底。
                let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: stream.url)
                if cookies.isEmpty {
                    rest[key] = value
                } else {
                    options[AVURLAssetHTTPCookiesKey] = cookies
                }
            default:
                rest[key] = value
            }
        }

        options[AVURLAssetPreferPreciseDurationAndTimingKey] = true
        if let mime = stream.mimeType, !mime.isEmpty {
            if #available(iOS 17.0, *) {
                options[AVURLAssetOverrideMIMETypeKey] = mime
            }
        }
        if !rest.isEmpty {
            options[privateHeaderFieldsKey] = rest
        }
        return options
    }
}
