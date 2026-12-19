import Foundation

// MARK: - 模组本地 KV 存储（对齐上游 folium.storage / electron modApi createModDataStore）
//
// 限制（foliumShared.json limits）：普通模组 1 MiB；音源类（source）模组 16 MiB。
// 持久化：ApplicationSupport/Mods/<id>/storage.json。JSON 可编码值；超限抛错。

public enum ModStorageError: LocalizedError {
    case limitExceeded(Int)
    case encodingFailed
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case .limitExceeded(let bytes): return "模组存储超限：\(bytes) 字节"
        case .encodingFailed: return "存储值编码失败"
        case .writeFailed: return "模组存储写盘失败"
        }
    }
}

final class ModStorageStore {
    static let standardMaxBytes = 1_048_576        // 1 MiB（foliumShared limits.standard.storage）
    static let sourceMaxBytes = 16_777_216         // 16 MiB（foliumShared limits.source.storage）

    let modId: String
    let maxBytes: Int
    private let fileURL: URL
    private var values: [String: JSONValue] = [:]
    private let lock = NSLock()

    init(modId: String, sourceExempt: Bool) {
        self.modId = modId
        self.maxBytes = sourceExempt ? Self.sourceMaxBytes : Self.standardMaxBytes
        let dir = AppPaths.mods.appendingPathComponent(modId, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("storage.json")
        load()
    }

    func get(_ key: String) -> JSONValue? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func has(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return values[key] != nil
    }

    func keys() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return Array(values.keys).sorted()
    }

    func set(_ key: String, _ value: JSONValue) throws {
        lock.lock(); defer { lock.unlock() }
        var candidate = values
        candidate[key] = value
        let data = try encode(candidate)
        guard data.count <= maxBytes else { throw ModStorageError.limitExceeded(data.count) }
        do {
            try persist(data)
        } catch {
            // 写盘失败不更新内存，保证内存与磁盘一致（JS 桥收到 false）。
            throw ModStorageError.writeFailed
        }
        values = candidate
    }

    func delete(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        guard let old = values.removeValue(forKey: key) else { return }
        do {
            let data = try encode(values)
            try persist(data)
        } catch {
            // 编码/写盘失败回滚内存删除，避免重启后旧值复活、内存与磁盘分叉。
            values[key] = old
        }
    }

    /// 当前占用字节数（调试/面板展示用）
    func totalBytes() -> Int {
        lock.lock(); defer { lock.unlock() }
        return (try? encode(values))?.count ?? 0
    }

    // MARK: - 私有

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: data) else { return }
        values = decoded
    }

    private func persist(_ data: Data) throws {
        try data.write(to: fileURL, options: .atomic)
    }

    private func encode(_ dict: [String: JSONValue]) throws -> Data {
        do {
            return try JSONEncoder().encode(dict)
        } catch {
            throw ModStorageError.encodingFailed
        }
    }
}
