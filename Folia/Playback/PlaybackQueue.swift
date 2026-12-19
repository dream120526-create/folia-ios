import Foundation

// MARK: - 播放队列纯逻辑（不依赖 AVFoundation，便于单测）
// 队列增删移动跳播；循环模式 / shuffle 下的下一曲、上一曲选择。
// 对齐上游 usePlaybackStore 的队列语义：repeat off 到队尾停止、all 循环、one 单曲循环；
// shuffle 开启时从其余歌曲中随机选取，避免连续重复当前曲。

public final class PlaybackQueue {

    public private(set) var songs: [Song]
    public private(set) var currentIndex: Int
    public var repeatMode: RepeatMode
    public var shuffleEnabled: Bool
    /// 注入随机源（测试可固定序列）；入参为候选数量，返回 [0, count)。
    private var randomIndex: (Int) -> Int

    public init(
        songs: [Song] = [],
        startAt: Int = 0,
        repeatMode: RepeatMode = .off,
        shuffleEnabled: Bool = false,
        randomIndex: @escaping (Int) -> Int = { Int.random(in: 0..<max(1, $0)) }
    ) {
        // 整列表装载同样按 uid 去重（保留首次出现顺序）；startAt 按原下标曲目的 uid 映射到去重后的位置。
        let targetUID = songs.indices.contains(startAt) ? songs[startAt].uid : nil
        var seen = Set<String>()
        let unique = songs.filter { seen.insert($0.uid).inserted }
        self.songs = unique
        if unique.isEmpty {
            self.currentIndex = -1
        } else if let targetUID, let mapped = unique.firstIndex(where: { $0.uid == targetUID }) {
            self.currentIndex = mapped
        } else {
            self.currentIndex = max(0, min(startAt, unique.count - 1))
        }
        self.repeatMode = repeatMode
        self.shuffleEnabled = shuffleEnabled
        self.randomIndex = randomIndex
    }

    // MARK: - 变更

    /// 追加到队尾：按 uid 去重（已在队列或本次入参中重复的曲目跳过），避免队列出现重复 uid 导致列表身份错乱。
    public func append(_ incoming: [Song]) {
        guard !incoming.isEmpty else { return }
        var existing = Set(songs.map { $0.uid })
        let fresh = incoming.filter { existing.insert($0.uid).inserted }
        guard !fresh.isEmpty else { return }
        songs.append(contentsOf: fresh)
        if currentIndex < 0 { currentIndex = 0 }
    }

    /// 插到当前曲之后（下一曲优先播放）：同样按 uid 去重。
    public func insertNext(_ incoming: [Song]) {
        guard !incoming.isEmpty else { return }
        var existing = Set(songs.map { $0.uid })
        let fresh = incoming.filter { existing.insert($0.uid).inserted }
        guard !fresh.isEmpty else { return }
        let insertAt: Int
        if songs.isEmpty {
            insertAt = 0
        } else {
            insertAt = currentIndex + 1
        }
        songs.insert(contentsOf: fresh, at: insertAt)
        if currentIndex < 0 { currentIndex = 0 }
    }

    public func remove(at index: Int) {
        guard songs.indices.contains(index) else { return }
        songs.remove(at: index)
        if songs.isEmpty {
            currentIndex = -1
            return
        }
        if index < currentIndex {
            currentIndex -= 1
        } else if index == currentIndex {
            // 删除当前曲：留在原位，新的当前曲顶替；越界则回退到末位。
            currentIndex = min(currentIndex, songs.count - 1)
        }
    }

    public func move(from source: Int, to destination: Int) {
        guard songs.indices.contains(source), songs.indices.contains(destination), source != destination else { return }
        let moved = songs.remove(at: source)
        songs.insert(moved, at: destination)
        // 同步 currentIndex 指向同一首歌。
        if source == currentIndex {
            currentIndex = destination
        } else if source < currentIndex && destination >= currentIndex {
            currentIndex -= 1
        } else if source > currentIndex && destination <= currentIndex {
            currentIndex += 1
        }
    }

    public func clear() {
        songs.removeAll()
        currentIndex = -1
    }

    public func jump(to index: Int) {
        guard songs.indices.contains(index) else { return }
        currentIndex = index
    }

    // MARK: - 选择

    /// 下一曲下标；repeat off 且已到队尾返回 nil（停止播放）。
    public func nextIndex() -> Int? {
        guard !songs.isEmpty else { return nil }
        guard repeatMode != .one else { return currentIndex }

        if shuffleEnabled, songs.count > 1 {
            // 随机选一首非当前曲；其余为空时按非 shuffle 规则收尾。
            var candidates = (0..<songs.count).filter { $0 != currentIndex }
            if candidates.isEmpty { return nil }
            let pick = randomIndex(candidates.count)
            return candidates[pick]
        }

        switch repeatMode {
        case .off:
            return currentIndex >= songs.count - 1 ? nil : currentIndex + 1
        case .all:
            return (currentIndex + 1) % songs.count
        case .one:
            return currentIndex
        }
    }

    /// 上一曲下标；播放进度 >3s 时引擎先重启当前曲，由引擎判断，这里只给队列下标。
    public func previousIndex() -> Int? {
        guard !songs.isEmpty else { return nil }
        if repeatMode == .off {
            return currentIndex <= 0 ? 0 : currentIndex - 1
        }
        return (currentIndex - 1 + songs.count) % songs.count
    }

    public var isEmpty: Bool { songs.isEmpty }
    public var count: Int { songs.count }
}
