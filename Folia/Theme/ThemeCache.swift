import Foundation

// MARK: - 主题缓存持久化（按歌曲指纹）

struct CachedTheme: Codable, Equatable, Sendable {
    var light: Theme
    var dark: Theme
    var source: String        // ai | cover | fallback
    var updatedAt: String
}

final class ThemeCache {
    private let fileURL: URL
    private(set) var entries: [String: CachedTheme] = [:]
    private let dateFormatter = ISO8601DateFormatter()
    /// 条目上限：超出按 updatedAt 最旧淘汰，防止 theme-cache.json 无限膨胀。
    private let maxEntries = 400

    init() {
        self.fileURL = AppPaths.applicationSupport.appendingPathComponent("theme-cache.json")
        load()
    }

    func entry(for fingerprint: String) -> CachedTheme? {
        guard var hit = entries[fingerprint] else { return nil }
        // LRU：命中即刷新时间戳（淘汰按 updatedAt 取最旧），避免常听旧主题被后来冷门新主题挤出上限。
        hit.updatedAt = dateFormatter.string(from: Date())
        entries[fingerprint] = hit
        // 命中刷新也落盘，避免进程被杀后热度回滚导致常听主题被淘汰。
        persist()
        return hit
    }

    func store(_ dual: DualTheme, fingerprint: String, source: String) {
        entries[fingerprint] = CachedTheme(
            light: dual.light, dark: dual.dark,
            source: source,
            updatedAt: dateFormatter.string(from: Date()))
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let oldest = entries.sorted { $0.value.updatedAt < $1.value.updatedAt }.prefix(overflow)
            for (key, _) in oldest { entries.removeValue(forKey: key) }
        }
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: CachedTheme].self, from: data) else { return }
        entries = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
