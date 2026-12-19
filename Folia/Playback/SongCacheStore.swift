import Foundation
import Combine

// MARK: - 歌曲缓存（对齐上游媒体缓存：非 DRM 流边播边落盘，LRU 修剪，容量上限可配）
// 缓存目录：Caches/Songs；清单 manifest.json 记录访问时间与字节数。
// DRM / external 路线不经过本类。UI 经 SongCacheStore.shared 读取用量并清除。

@MainActor
public final class SongCacheStore: ObservableObject {

    public static let shared = SongCacheStore()

    /// 当前缓存总字节数（发布给设置页）。
    @Published public private(set) var usedBytes: Int64 = 0

    private struct CacheEntry: Codable {
        var lastAccess: Date
        var size: Int64
    }

    private let fileManager = FileManager.default
    private let manifestName = "manifest.json"
    private var entries: [String: CacheEntry] = [:]

    private var cacheDir: URL {
        let url = AppPaths.caches.appendingPathComponent("Songs", isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var manifestURL: URL {
        cacheDir.appendingPathComponent(manifestName)
    }

    private init() {
        loadManifest()
        refreshUsedBytes()
    }

    // MARK: 查询

    /// 已完整落盘的缓存文件；不存在返回 nil。命中时刷新访问时间。
    public func cachedFileURL(for song: Song) -> URL? {
        guard let entry = entries[song.uid] else { return nil }
        let url = fileURL(for: song)
        guard fileManager.fileExists(atPath: url.path) else {
            entries.removeValue(forKey: song.uid)
            saveManifest()
            refreshUsedBytes()
            return nil
        }
        entries[song.uid]?.lastAccess = Date()
        saveManifest()
        refreshUsedBytes()
        return url
    }

    // MARK: 写入与修剪

    /// 把已下载完成的文件收入缓存，随后按上限 LRU 修剪。
    public func store(song: Song, at sourceURL: URL) throws {
        let destination = fileURL(for: song)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: sourceURL, to: destination)
        let size = fileSize(at: destination)
        entries[song.uid] = CacheEntry(lastAccess: Date(), size: size)
        saveManifest()
        evictIfNeeded(limitBytes: Self.currentLimitBytes())
        refreshUsedBytes()
    }

    /// 后台下载一首非 DRM 流；失败只记日志，不留半成品。
    public func download(song: Song, stream: AudioStream) async {
        var request = URLRequest(url: stream.url)
        stream.headers?.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let tempURL = try await downloadTaskURL(request)
            try store(song: song, at: tempURL)
        } catch {
            FoliaLog.info("SongCache", "download failed: \(error.localizedDescription)")
        }
    }

    /// 清空全部缓存（设置页「清除缓存」调用）。
    public func clear() async {
        try? fileManager.removeItem(at: cacheDir)
        entries.removeAll()
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        saveManifest()
        refreshUsedBytes()
    }

    // MARK: - 私有

    private func fileURL(for song: Song) -> URL {
        cacheDir.appendingPathComponent("\(song.uid).cache")
    }

    private func fileSize(at url: URL) -> Int64 {
        (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    private static func currentLimitBytes() -> Int64 {
        let mb = AppEnvironment.shared.settings.value(PlaybackSettingsKeys.cacheLimitMB)
        guard mb > 0 else { return .max } // 0 = 不限
        return Int64(mb) * 1024 * 1024
    }

    private func refreshUsedBytes() {
        usedBytes = entries.values.reduce(0) { $0 + $1.size }
    }

    private func evictIfNeeded(limitBytes: Int64) {
        let records = entries.map { CacheEntryRecord(uid: $0.key, lastAccess: $0.value.lastAccess, size: $0.value.size) }
        let evicted = CacheEvictionPolicy.evictedUids(entries: records, limitBytes: limitBytes)
        for uid in evicted {
            let url = fileURL(for: Song(uid: uid))
            try? fileManager.removeItem(at: url)
            entries.removeValue(forKey: uid)
        }
        saveManifest()
    }

    private func downloadTaskURL(_ request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: request) { url, response, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(throwing: SourceError(.invalidResponse, "下载地址为空"))
                    return
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    continuation.resume(throwing: SourceError(.invalidResponse, "缓存下载失败 HTTP \(http.statusCode)", httpStatus: http.statusCode))
                    return
                }
                // downloadTask 的临时文件在 completion handler 返回后即被系统删除：
                // 必须在 handler 里先挪到自己的临时路径，再 resume continuation 交给主线程 store。
                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("folia-cache-\(UUID().uuidString).tmp")
                do {
                    try FileManager.default.moveItem(at: url, to: staging)
                    continuation.resume(returning: staging)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            task.resume()
        }
    }

    private func loadManifest() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func saveManifest() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: manifestURL)
    }
}

private extension Song {
    init(uid: String) {
        let parts = uid.split(separator: ":", maxSplits: 1)
        let source = parts.first.map(String.init) ?? "local"
        let id = parts.count > 1 ? String(parts[1]) : uid
        self.init(source: source, id: id, title: "", artists: [])
    }
}
