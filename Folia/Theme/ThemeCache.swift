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

    init() {
        self.fileURL = AppPaths.applicationSupport.appendingPathComponent("theme-cache.json")
        load()
    }

    func entry(for fingerprint: String) -> CachedTheme? { entries[fingerprint] }

    func store(_ dual: DualTheme, fingerprint: String, source: String) {
        entries[fingerprint] = CachedTheme(
            light: dual.light, dark: dual.dark,
            source: source,
            updatedAt: dateFormatter.string(from: Date()))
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
