import Foundation
import Combine
import SwiftUI

// MARK: - 本地曲库存储（ObservableObject；UI 桥 LibraryBridge 直接持有本类型）
// 契约（对齐任务书）：
//  - @Published songs：曲库歌曲发布。
//  - importFiles(urls:) async：批量导入音频（安全作用域书签/目录读取）。
//  - rescan()：后台扫描增量更新（新增 / 变更 / 移除）。

@MainActor
public final class LocalLibraryStore: ObservableObject {

    @Published public private(set) var songs: [Song] = []

    private let index: LocalIndexStore
    private var tracks: [String: LocalTrack] = [:]
    private let queue = DispatchQueue(label: "folia.local.scan")

    public init() {
        let dbURL = AppPaths.applicationSupport.appendingPathComponent("LocalLibrary.sqlite", isDirectory: false)
        index = LocalIndexStore(dbPath: dbURL)
        try? index.open()
        reload()
    }

    // MARK: 浏览

    public var folderGroups: [(name: String, count: Int)] {
        index.folders().map { ($0.name.isEmpty ? "根目录" : $0.name, $0.count) }
    }

    public var albumGroups: [(name: String, count: Int)] {
        index.albums().map { ($0.name, $0.count) }
    }

    public var artistGroups: [(name: String, count: Int)] {
        index.artists()
    }

    public func songs(inFolder folder: String) -> [Song] {
        index.songs(inFolder: folder).map { makeSong($0) }
    }

    public func songs(inAlbum album: String) -> [Song] {
        index.songs(inAlbum: album).map { makeSong($0) }
    }

    public func songs(byArtist artist: String) -> [Song] {
        index.songs(byArtist: artist).map { makeSong($0) }
    }

    public func searchSongs(_ keyword: String) -> [Song] {
        index.search(keyword: keyword).map { makeSong($0) }
    }

    func track(byID id: String) -> LocalTrack? { tracks[id] }

    // MARK: 导入

    public func importFiles(urls: [URL]) async {
        for url in urls {
            await importOne(url)
        }
        reload()
    }

    private func importOne(_ url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard LocalMetadataReader.isAudioFile(url) else { return }
        let destination = uniqueDestination(for: url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
        } catch {
            return
        }

        let metadata = await LocalMetadataReader.read(url: destination)
        let relative = Self.relativePath(of: destination)
        let id = SourceCrypto.md5Hex(relative)

        // 封面落缓存。
        var coverFileName: String?
        if let cover = metadata.coverData {
            coverFileName = writeCover(id: id, data: cover)
        }

        // 同名 .lrc 侧车：源目录配对（导入时源文件与侧车通常并列）；仅复制成功才记路径，避免引用缺失文件。
        var sidecarPath: String?
        if let sidecar = LocalMetadataReader.sidecarLyricURL(for: url) {
            let sidecarDestination = destination.deletingPathExtension().appendingPathExtension("lrc")
            do {
                try FileManager.default.copyItem(at: sidecar, to: sidecarDestination)
                sidecarPath = Self.relativePath(of: sidecarDestination)
            } catch {
                FoliaLog.info("LocalLibrary", "sidecar copy failed: \(error.localizedDescription)")
                sidecarPath = nil
            }
        }

        let track = LocalTrack(
            id: id,
            relativePath: relative,
            title: metadata.title,
            artistNames: metadata.artistNames,
            albumName: metadata.albumName,
            albumArtist: metadata.albumArtist,
            durationMs: metadata.durationMs,
            genre: metadata.genre,
            year: metadata.year,
            trackNumber: metadata.trackNumber,
            discNumber: metadata.discNumber,
            coverFileName: coverFileName,
            sidecarLyricPath: sidecarPath,
            embeddedLyric: metadata.embeddedLyric,
            fileSize: (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0,
            modifiedAt: Date(),
            addedAt: Date(),
            folder: Self.folder(of: relative),
            contentType: nil
        )
        tracks[track.id] = track
        do {
            try index.upsert(track)
        } catch {
            // 写库失败回滚内存，避免内存/索引分叉后下次 reload 把新增曲目静默回滚。
            tracks.removeValue(forKey: track.id)
            FoliaLog.info("LocalLibrary", "index upsert failed: \(error.localizedDescription)")
        }
    }

    // MARK: 扫描

    private var isScanning = false

    /// 扫描增量更新：文件枚举 / 读元数据 / 造记录全部放后台串行队列，完成回主线程做增量写库并发布。
    /// 后台只产出 upserts / deletions，不直接覆盖内存；收尾在主线程以当前 tracks 为基线合并，
    /// 写库用增量事务（applyScanChanges）替代全表 DELETE，扫描期间并发导入的曲目不会被旧快照清掉；
    /// 写库失败整体回滚，内存保持不变（只有写库成功才 reload）。
    public func rescan() {
        guard !isScanning else { return }
        isScanning = true
        let root = AppPaths.localMusic
        let snapshot = tracks
        queue.async { [weak self] in
            let scanned = Self.audioFiles(in: root)
            var seen: Set<String> = []
            var upserts: [LocalTrack] = []

            for fileURL in scanned {
                let relative = Self.relativePath(of: fileURL)
                seen.insert(relative)
                let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
                let mtime = (attrs?[.modificationDate] as? Date) ?? Date()
                let size = (attrs?[.size] as? Int64) ?? 0
                let id = SourceCrypto.md5Hex(relative)

                if let existing = snapshot[id] {
                    if existing.fileSize != size || existing.modifiedAt != mtime {
                        let metadata = LocalMetadataReader.readSync(url: fileURL)
                        let updated = Self.refresh(existing, metadata: metadata, size: size, mtime: mtime, fileURL: fileURL)
                        if updated != existing { upserts.append(updated) }
                    }
                } else {
                    let metadata = LocalMetadataReader.readSync(url: fileURL)
                    let track = LocalTrack(
                        id: id, relativePath: relative,
                        title: metadata.title, artistNames: metadata.artistNames,
                        albumName: metadata.albumName, albumArtist: metadata.albumArtist,
                        durationMs: metadata.durationMs, genre: metadata.genre, year: metadata.year,
                        trackNumber: metadata.trackNumber, discNumber: metadata.discNumber,
                        coverFileName: nil,
                        sidecarLyricPath: LocalMetadataReader.sidecarLyricURL(for: fileURL).map { Self.relativePath(of: $0) },
                        embeddedLyric: metadata.embeddedLyric,
                        fileSize: size, modifiedAt: mtime, addedAt: Date(),
                        folder: Self.folder(of: relative), contentType: nil
                    )
                    upserts.append(track)
                }
            }

            // 已不存在的文件：只针对扫描开始时快照里存在、且磁盘上看不到的曲目。
            let deletedIds = snapshot.values
                .filter { !seen.contains($0.relativePath) }
                .map { $0.id }

            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isScanning = false }
                // 扫描期间并发导入/变更的曲目（当前 tracks 里不在 snapshot 中的）一律保留，不被扫描结果覆盖或删除。
                let concurrentIds = Set(self.tracks.keys).subtracting(snapshot.keys)
                let effectiveUpserts = upserts.filter { !concurrentIds.contains($0.id) }
                let effectiveDeletions = deletedIds.filter { id in
                    guard !concurrentIds.contains(id) else { return false }
                    // 并发导入复用了同 id：仅当内存记录仍与扫描前快照一致时才视为可删。
                    guard let current = self.tracks[id], let old = snapshot[id] else { return false }
                    return current.fileSize == old.fileSize && current.modifiedAt == old.modifiedAt
                }
                guard !effectiveUpserts.isEmpty || !effectiveDeletions.isEmpty else {
                    self.reload()
                    return
                }
                do {
                    try self.index.applyScanChanges(upserts: effectiveUpserts, deletions: effectiveDeletions)
                    self.reload()
                } catch {
                    // 写库失败已 ROLLBACK：不改内存，保持与库一致。
                    FoliaLog.info("LocalLibrary", "applyScanChanges failed: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: 内部

    private func reload() {
        let all = index.allTracks()
        tracks = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        songs = all.map { makeSong($0) }
    }

    private func makeSong(_ track: LocalTrack) -> Song {
        let artists = track.artistNames.map { ArtistRef(id: $0, name: $0) }
        let album = AlbumRef(id: track.albumName, name: track.albumName.isEmpty ? "未知专辑" : track.albumName)
        var coverUrl: String?
        if let coverFileName = track.coverFileName {
            coverUrl = coverCacheURL(name: coverFileName)?.absoluteString
        }
        var data: [String: JSONValue] = ["localPath": .string(track.relativePath)]
        if let genre = track.genre { data["genre"] = .string(genre) }
        if let year = track.year { data["year"] = .number(Double(year)) }
        return Song(
            source: "local", id: track.id, title: track.title, artists: artists,
            album: album, durationMs: track.durationMs, coverUrl: coverUrl,
            data: data, localPath: track.relativePath
        )
    }

    private func uniqueDestination(for fileName: String) -> URL {
        let dir = AppPaths.localMusic
        var candidate = dir.appendingPathComponent(fileName)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nsName = fileName as NSString
            let stem = nsName.deletingPathExtension
            let ext = nsName.pathExtension
            candidate = dir.appendingPathComponent("\(stem) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }

    private func writeCover(id: String, data: Data) -> String {
        let ext: String
        let header = data.prefix(4)
        if header.starts(with: [0xFF, 0xD8, 0xFF]) { ext = "jpg" }
        else if header.starts(with: [0x89, 0x50, 0x4E, 0x47]) { ext = "png" }
        else { ext = "jpg" }
        let name = "\(id).\(ext)"
        let url = coverCacheURL(name: name)!
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
        return name
    }

    private func coverCacheURL(name: String) -> URL? {
        AppPaths.imageCache.appendingPathComponent("local").appendingPathComponent(name)
    }

    nonisolated private static func refresh(_ existing: LocalTrack, metadata: LocalFileMetadata,
                               size: Int64, mtime: Date, fileURL: URL) -> LocalTrack {
        var updated = existing
        updated.title = metadata.title
        updated.artistNames = metadata.artistNames
        updated.albumName = metadata.albumName
        updated.albumArtist = metadata.albumArtist
        updated.genre = metadata.genre
        updated.year = metadata.year
        updated.trackNumber = metadata.trackNumber
        updated.discNumber = metadata.discNumber
        updated.durationMs = metadata.durationMs
        updated.embeddedLyric = metadata.embeddedLyric
        updated.fileSize = size
        updated.modifiedAt = mtime
        updated.folder = Self.folder(of: existing.relativePath)
        if let sidecar = LocalMetadataReader.sidecarLyricURL(for: fileURL) {
            updated.sidecarLyricPath = Self.relativePath(of: sidecar)
        }
        return updated
    }

    nonisolated private static func audioFiles(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var out: [URL] = []
        for case let url as URL in enumerator {
            if LocalMetadataReader.isAudioFile(url) { out.append(url) }
        }
        return out.sorted { $0.path < $1.path }
    }

    nonisolated private static func relativePath(of url: URL) -> String {
        let root = AppPaths.localMusic.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root) else { return url.lastPathComponent }
        return String(path.dropFirst(root.count).drop(while: { $0 == "/" }))
    }

    nonisolated private static func folder(of relative: String) -> String {
        (relative as NSString).deletingLastPathComponent
    }
}
