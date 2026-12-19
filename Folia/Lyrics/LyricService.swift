import Foundation
import Combine

// MARK: - 歌词服务（对齐 LyricProviding 契约）
// 加载链：本地内嵌 / 侧车文件 → 音源 lyrics(for:) → 跨源 lyricsCrossSource 匹配；
// 按歌曲缓存（ApplicationSupport/LyricCache）；偏移、歌词时钟、手动指定歌词。

@MainActor
public final class LyricService: LyricProviding {
    public static let shared = LyricService()

    private let lyricSubject = CurrentValueSubject<LyricData, Never>(.empty)
    public var lyricPublisher: AnyPublisher<LyricData, Never> { lyricSubject.eraseToAnyPublisher() }

    public private(set) var lyric: LyricData {
        didSet { lyricSubject.send(lyric) }
    }

    private let settings = SettingsStore.shared
    private var memoryCache: [String: LyricData] = [:]
    private var currentSongUID: String?

    private let cacheDirectory: URL? = {
        let fm = FileManager.default
        guard let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                       appropriateFor: nil, create: true) else { return nil }
        let dir = support.appendingPathComponent("LyricCache", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {
        self.lyric = .empty
    }

    // MARK: 偏移（对齐 AppSettings.lyricOffsetSec：正 = 歌词提前）

    public var offsetSec: Double {
        get { settings.value(AppSettings.lyricOffsetSec) }
        set { settings.set(AppSettings.lyricOffsetSec, newValue) }
    }

    /// 歌词时钟：正偏移把歌词时间向前拨（提前出现），lyricTime = playbackTime + offsetSec。
    public func lyricTime(playbackTime: Double) -> Double {
        max(playbackTime + offsetSec, 0)
    }

    // MARK: 加载入口

    public func loadLyrics(for song: Song) async {
        let uid = song.uid
        currentSongUID = uid

        if let cached = memoryCache[uid] {
            lyric = Self.annotate(cached)
            return
        }
        if let disk = readDiskCache(uid) {
            memoryCache[uid] = disk
            lyric = Self.annotate(disk)
            return
        }

        var loaded: LyricData?

        // 1. 本地内嵌（song.data.lyric）与侧车文件
        if let embedded = parseEmbedded(song) { loaded = embedded }
        if loaded == nil, let sidecar = loadSidecar(song) { loaded = sidecar }

        // 2. 音源自身歌词
        if loaded == nil {
            for source in enabledSources() {
                do {
                    if let data = try await source.lyrics(for: song) {
                        var copy = data
                        copy.providerSource = source.id
                        copy.providerSongId = song.id
                        loaded = copy
                        break
                    }
                } catch {
                    FoliaLog.info("LyricService", "\(source.id) lyrics 失败: \(error.localizedDescription)")
                }
            }
        }

        // 3. 跨源匹配：取回后按歌名规范化 / 时长门槛 / 歌手比对评分，未达标则换下一个来源
        if loaded == nil {
            let target = LyricMatchTarget(title: song.title, artist: song.artistNames,
                                          album: song.album?.name, durationMs: song.durationMs)
            for source in enabledSources() where source.capabilities.contains(.crossSourceLyrics) {
                do {
                    guard let data = try await source.lyricsCrossSource(for: song) else { continue }
                    var copy = data
                    copy.providerSource = source.id
                    copy.providerSongId = song.id
                    let candidate = LyricMatchCandidate(title: copy.title ?? "", artist: copy.artist ?? "",
                                                        album: nil, durationMs: nil)
                    let match = LyricMatchScorer.score(target: target, candidate: candidate)
                    let hasMetadata = !(copy.title ?? "").isEmpty || !(copy.artist ?? "").isEmpty
                    if hasMetadata && !match.accepted {
                        FoliaLog.info("LyricService", "\(source.id) 跨源匹配未达标 score=\(match.score)，跳过")
                        continue
                    }
                    loaded = copy
                    break
                } catch {
                    FoliaLog.info("LyricService", "\(source.id) 跨源歌词失败: \(error.localizedDescription)")
                }
            }
        }

        guard let result = loaded else {
            if currentSongUID == uid { lyric = .empty }
            return
        }
        memoryCache[uid] = result
        writeDiskCache(uid, result)
        // 快速切歌：await 回来发现当前歌已经换了，别让旧歌歌词覆盖新歌。
        if currentSongUID == uid { lyric = Self.annotate(result) }
    }

    public func setManualLyrics(_ data: LyricData, for song: Song) {
        var copy = data
        copy.providerSource = "manual"
        copy.providerSongId = song.id
        memoryCache[song.uid] = copy
        writeDiskCache(song.uid, copy)
        currentSongUID = song.uid
        lyric = Self.annotate(copy)
    }

    // MARK: 本地侧车

    private func loadSidecar(_ song: Song) -> LyricData? {
        guard let localPath = song.localPath,
              let base = URL(string: localPath)?.deletingPathExtension() else { return nil }
        let fm = FileManager.default
        let extensions = ["lrc", "krc", "qrc", "yrc", "awlrc", "ttml", "ttml.xml", "vtt"]
        for ext in extensions {
            let candidate = base.appendingPathExtension(ext)
            if fm.fileExists(atPath: candidate.path),
               let raw = try? String(contentsOf: candidate, encoding: .utf8),
               let parsed = LyricTextParser().parse(raw) {
                var copy = parsed
                copy.providerSource = "local"
                copy.providerSongId = song.id
                return copy
            }
        }
        return nil
    }

    private func parseEmbedded(_ song: Song) -> LyricData? {
        guard let raw = song.data?["lyric"]?.stringValue,
              let parsed = LyricTextParser().parse(raw) else { return nil }
        var copy = parsed
        copy.providerSource = "local"
        copy.providerSongId = song.id
        return copy
    }

    // MARK: 音源

    private func enabledSources() -> [AudioSource] {
        AppEnvironment.shared.sources.enabledSources
    }

    // MARK: 磁盘缓存

    private func cacheFileURL(_ uid: String) -> URL? {
        guard let dir = cacheDirectory else { return nil }
        let safe = uid.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("\(safe).json")
    }

    private func readDiskCache(_ uid: String) -> LyricData? {
        guard let url = cacheFileURL(uid),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LyricData.self, from: data) else { return nil }
        return decoded
    }

    private func writeDiskCache(_ uid: String, _ data: LyricData) {
        guard let url = cacheFileURL(uid),
              let encoded = try? JSONEncoder().encode(data) else { return }
        try? encoded.write(to: url)
    }

    // MARK: 回填分词

    private static func annotate(_ data: LyricData) -> LyricData {
        var copy = data
        copy.lines = copy.lines.map { LyricSegmentation.applyAutoSegments($0) }
        return copy
    }
}
