import Foundation
import Combine

// MARK: - 最近播放历史
// 跨启动保留的最近播放列表：去重（同一首置顶）、上限 200 条，UserDefaults JSON 持久化。
// UI 最近播放页直接用 RecentPlayHistory.shared 渲染；引擎在曲目成功出声时记录。

@MainActor
public final class RecentPlayHistory: ObservableObject {

    public static let shared = RecentPlayHistory()

    /// 最近播放，首条为最近一次播放。
    @Published public private(set) var songs: [Song] = []

    private let storageKey = "playback.recentHistory"
    private let limit = 200
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public convenience init() {
        self.init(defaults: .standard)
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        load()
    }

    /// 记录一首曲目：已有则移到最前，超过上限丢弃最旧；持久化。
    public func record(_ song: Song) {
        songs.removeAll { $0.uid == song.uid }
        songs.insert(song, at: 0)
        if songs.count > limit {
            songs.removeLast(songs.count - limit)
        }
        persist()
    }

    public func remove(_ song: Song) {
        songs.removeAll { $0.uid == song.uid }
        persist()
    }

    public func clear() {
        songs.removeAll()
        persist()
    }

    // MARK: - 持久化

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            let stored = try decoder.decode([Song].self, from: data)
            songs = Array(stored.prefix(limit))
        } catch {
            FoliaLog.info("RecentHistory", "decode failed: \(error.localizedDescription)")
            songs = []
        }
    }

    private func persist() {
        do {
            let data = try encoder.encode(songs)
            defaults.set(data, forKey: storageKey)
        } catch {
            FoliaLog.info("RecentHistory", "encode failed: \(error.localizedDescription)")
        }
    }
}
