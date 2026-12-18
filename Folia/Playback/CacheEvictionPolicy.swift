import Foundation

// MARK: - 缓存 LRU 修剪纯逻辑（不碰文件系统，便于单测）

/// 一条缓存记录（时间戳 + 字节数）。
public struct CacheEntryRecord: Hashable, Sendable {
    public let uid: String
    public let lastAccess: Date
    public let size: Int64

    public init(uid: String, lastAccess: Date, size: Int64) {
        self.uid = uid
        self.lastAccess = lastAccess
        self.size = size
    }
}

public enum CacheEvictionPolicy {

    /// 在给定容量上限下应被淘汰的条目（最久未用优先）；limitBytes ≤ 0 表示不限。
    public static func evictedUids(entries: [CacheEntryRecord], limitBytes: Int64) -> [String] {
        guard limitBytes > 0 else { return [] }
        var ordered = entries.sorted { $0.lastAccess < $1.lastAccess }
        var total = ordered.reduce(0) { $0 + $1.size }
        var evicted: [String] = []
        while total > limitBytes, let oldest = ordered.first {
            evicted.append(oldest.uid)
            total -= oldest.size
            ordered.removeFirst()
        }
        return evicted
    }
}
