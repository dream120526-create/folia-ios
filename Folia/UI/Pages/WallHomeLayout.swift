import Foundation

// MARK: - Folia 海报墙布局（精确移植上游 Bravais wall 模板）
//
// 上游 src/components/wall/blockTemplates.ts：
// 12 列 × 8 行 = 每块 12 个槽位、4 套模板、每套 4 种镜像；
// 块方向 orientation = 模板序号 * 4 + hash(块列, 块行) % 4。
// 这里保持纯值计算、不依赖 SwiftUI，便于单测验证「12×8 每格恰被覆盖一次」。

struct WallSlot: Equatable, Sendable {
    let col: Int
    let row: Int
    let cols: Int
    let rows: Int
    var area: Int { cols * rows }
}

enum WallAction: String, Equatable, Sendable {
    case favorites
    case daily
    case local
    case playlists
    case search
}

enum WallTileKind: Equatable, Sendable {
    case song(Song)
    case playlist(PlaylistSummary)
    case action(WallAction)
}

struct WallTile: Identifiable, Equatable, Sendable {
    let id: String
    let kind: WallTileKind
    let title: String
    let subtitle: String?
    let coverUrl: String?
    let symbol: String
    let tintHex: String?
    let isFeature: Bool

    init(id: String, kind: WallTileKind, title: String, subtitle: String?,
         coverUrl: String? = nil, symbol: String = "music.note",
         tintHex: String? = nil, isFeature: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.symbol = symbol
        self.tintHex = tintHex
        self.isFeature = isFeature
    }
}

struct WallSlotPlacement: Equatable, Sendable {
    let block: Int
    let slotIndex: Int
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct WallAssignedTile: Identifiable, Equatable, Sendable {
    let placement: WallSlotPlacement
    let tile: WallTile?
    var id: String { "\(placement.block)-\(placement.slotIndex)-\(tile?.id ?? "empty")" }
}

enum WallHomeLayout {
    static let blockColumns = 12
    static let blockRows = 8
    static let slotsPerBlock = 12
    static let gapRatio: Double = 8.0 / 136.0
    static let maxBlocks = 4

    /// 与上游 blockTemplates.ts 逐项一致（4 套 × 12 槽，每套完整铺满 12×8）。
    static let templates: [[WallSlot]] = [
        [
            WallSlot(col: 0, row: 0, cols: 3, rows: 2),
            WallSlot(col: 3, row: 0, cols: 6, rows: 4),
            WallSlot(col: 9, row: 0, cols: 3, rows: 2),
            WallSlot(col: 0, row: 2, cols: 3, rows: 2),
            WallSlot(col: 9, row: 2, cols: 3, rows: 4),
            WallSlot(col: 0, row: 4, cols: 4, rows: 4),
            WallSlot(col: 4, row: 4, cols: 2, rows: 2),
            WallSlot(col: 6, row: 4, cols: 3, rows: 2),
            WallSlot(col: 4, row: 6, cols: 2, rows: 2),
            WallSlot(col: 6, row: 6, cols: 2, rows: 2),
            WallSlot(col: 8, row: 6, cols: 2, rows: 2),
            WallSlot(col: 10, row: 6, cols: 2, rows: 2),
        ],
        [
            WallSlot(col: 0, row: 0, cols: 2, rows: 3),
            WallSlot(col: 2, row: 0, cols: 2, rows: 3),
            WallSlot(col: 4, row: 0, cols: 2, rows: 3),
            WallSlot(col: 6, row: 0, cols: 6, rows: 4),
            WallSlot(col: 0, row: 3, cols: 6, rows: 2),
            WallSlot(col: 6, row: 4, cols: 2, rows: 4),
            WallSlot(col: 8, row: 4, cols: 2, rows: 4),
            WallSlot(col: 10, row: 4, cols: 2, rows: 2),
            WallSlot(col: 0, row: 5, cols: 2, rows: 3),
            WallSlot(col: 2, row: 5, cols: 2, rows: 3),
            WallSlot(col: 4, row: 5, cols: 2, rows: 3),
            WallSlot(col: 10, row: 6, cols: 2, rows: 2),
        ],
        [
            WallSlot(col: 0, row: 0, cols: 6, rows: 4),
            WallSlot(col: 6, row: 0, cols: 6, rows: 3),
            WallSlot(col: 6, row: 3, cols: 4, rows: 3),
            WallSlot(col: 10, row: 3, cols: 2, rows: 2),
            WallSlot(col: 0, row: 4, cols: 4, rows: 2),
            WallSlot(col: 4, row: 4, cols: 2, rows: 2),
            WallSlot(col: 10, row: 5, cols: 2, rows: 3),
            WallSlot(col: 0, row: 6, cols: 2, rows: 2),
            WallSlot(col: 2, row: 6, cols: 2, rows: 2),
            WallSlot(col: 4, row: 6, cols: 2, rows: 2),
            WallSlot(col: 6, row: 6, cols: 2, rows: 2),
            WallSlot(col: 8, row: 6, cols: 2, rows: 2),
        ],
        [
            WallSlot(col: 0, row: 0, cols: 2, rows: 2),
            WallSlot(col: 2, row: 0, cols: 2, rows: 2),
            WallSlot(col: 4, row: 0, cols: 4, rows: 3),
            WallSlot(col: 8, row: 0, cols: 2, rows: 4),
            WallSlot(col: 10, row: 0, cols: 2, rows: 4),
            WallSlot(col: 0, row: 2, cols: 2, rows: 3),
            WallSlot(col: 2, row: 2, cols: 2, rows: 2),
            WallSlot(col: 4, row: 3, cols: 4, rows: 3),
            WallSlot(col: 2, row: 4, cols: 2, rows: 2),
            WallSlot(col: 8, row: 4, cols: 4, rows: 4),
            WallSlot(col: 0, row: 5, cols: 2, rows: 3),
            WallSlot(col: 2, row: 6, cols: 6, rows: 2),
        ],
    ]

    /// 与上游 tsx 相同的 32 位整数混合（Math.imul 语义 = 无符号 32 位截断乘法）。
    static func hash(column: Int, row: Int) -> UInt32 {
        var value = UInt32(truncatingIfNeeded: column) &* 0x9E37_79B1
        value ^= UInt32(truncatingIfNeeded: row) &* 0x85EB_CA6B
        value = (value ^ (value >> 15)) &* 0x2C1B_3C6D
        value ^= value >> 12
        return value
    }

    static func templateIndex(column: Int, row: Int) -> Int {
        let raw = (column + row * 2) % templates.count
        return (raw + templates.count) % templates.count
    }

    static func reflection(column: Int, row: Int) -> Int {
        Int(hash(column: column, row: row) % 4)
    }

    /// 返回按镜像变换后的槽位。reflection: bit0 水平翻转，bit1 垂直翻转。
    static func slots(column: Int, row: Int) -> [WallSlot] {
        let base = templates[templateIndex(column: column, row: row)]
        let flip = reflection(column: column, row: row)
        let flipX = flip & 1 != 0
        let flipY = flip & 2 != 0
        return base.map { slot in
            let newCol = flipX ? blockColumns - slot.col - slot.cols : slot.col
            let newRow = flipY ? blockRows - slot.row - slot.rows : slot.row
            return WallSlot(col: newCol, row: newRow, cols: slot.cols, rows: slot.rows)
        }
    }

    static func blockCount(forItemCount count: Int) -> Int {
        guard count > 0 else { return 1 }
        return min(maxBlocks, max(1, Int(ceil(Double(count) / Double(slotsPerBlock)))))
    }

    static func pitch(forWidth width: Double) -> Double {
        max(width, 1) / Double(blockColumns)
    }

    static func blockHeight(forWidth width: Double) -> Double {
        Double(blockRows) * pitch(forWidth: width)
    }

    static func totalHeight(blockCount: Int, width: Double) -> Double {
        Double(blockCount) * blockHeight(forWidth: width)
    }

    /// 把连续的单列块展开成屏幕坐标（y 永久为正值；相邻块之间自然留出一个 gap）。
    static func placements(blockCount: Int, width: Double) -> [WallSlotPlacement] {
        let p = pitch(forWidth: width)
        let gap = p * gapRatio
        var result: [WallSlotPlacement] = []
        result.reserveCapacity(blockCount * slotsPerBlock)
        for block in 0..<max(1, blockCount) {
            let blockSlots = slots(column: 0, row: block)
            for (index, slot) in blockSlots.enumerated() {
                result.append(WallSlotPlacement(
                    block: block,
                    slotIndex: index,
                    x: Double(slot.col) * p,
                    y: Double(block * blockRows + slot.row) * p,
                    width: Double(slot.cols) * p - gap,
                    height: Double(slot.rows) * p - gap
                ))
            }
        }
        return result
    }

    // MARK: - 手机 Bravais 画布（保持桌面级格子大小 → 12 列块比屏幕宽，二维拖动画布）

    static let moveColumnsVisible: Double = 5.8
    static let moveRowsVisible: Double = 5.2

    /// 手机横向（本 App 锁定横屏）下保持封面可读的格子尺寸：
    /// 一屏约 5.8 列 × 5.2 行；12×8 的 Bravais 块自然比屏幕更宽更高，靠二维拖动浏览，
    /// 而不是把 12 列硬压进 393pt 宽导致每格只剩 30pt 的缩略图。
    static func mobilePitch(viewportWidth: Double, viewportHeight: Double) -> Double {
        let w = max(viewportWidth, 1)
        let h = max(viewportHeight, 1)
        let raw = min(w / moveColumnsVisible, h / moveRowsVisible)
        return max(58, min(96, raw))
    }

    static func gridSize(blocksWide: Int, blocksHigh: Int, pitch: Double) -> (width: Double, height: Double) {
        (
            Double(max(1, blocksWide) * blockColumns) * pitch,
            Double(max(1, blocksHigh) * blockRows) * pitch
        )
    }

    /// 生成 blocksWide × blocksHigh 个 Bravais 块拼成的无限感墙面的绝对坐标。
    /// 每块按上游 (块列, 块行) 的模板/镜像定向铺满 12×8，块与块之间无缝衔接。
    static func gridPlacements(blocksWide: Int = 2, blocksHigh: Int = 2, pitch: Double) -> [WallSlotPlacement] {
        let wide = max(1, blocksWide)
        let high = max(1, blocksHigh)
        let p = max(pitch, 1)
        let gap = p * gapRatio
        var result: [WallSlotPlacement] = []
        result.reserveCapacity(wide * high * slotsPerBlock)
        for br in 0..<high {
            for bc in 0..<wide {
                let block = br * wide + bc
                let blockSlots = slots(column: bc, row: br)
                for (index, slot) in blockSlots.enumerated() {
                    result.append(WallSlotPlacement(
                        block: block,
                        slotIndex: index,
                        x: Double(bc * blockColumns + slot.col) * p,
                        y: Double(br * blockRows + slot.row) * p,
                        width: Double(slot.cols) * p - gap,
                        height: Double(slot.rows) * p - gap
                    ))
                }
            }
        }
        return result
    }

    /// 全槽位铺满（无空画框）：每块最大槽位放功能主卡，其它槽位按顺序循环铺歌单/歌曲封面；
    /// 素材多于槽位时优先展示排在前面的条目，少于槽位时循环复用让墙始终完整。
    static func assignGrid(tiles: [WallTile], to placements: [WallSlotPlacement]) -> [WallAssignedTile] {
        guard !tiles.isEmpty, !placements.isEmpty else { return [] }
        let grouped = Dictionary(grouping: placements, by: \.block)
        let blockKeys = grouped.keys.sorted()
        let features = tiles.filter(\.isFeature)
        let normals = tiles.filter { !$0.isFeature }
        let heroCount = min(blockKeys.count, features.count)
        // 多出来的功能卡（例如搜索）也进入普通槽位轮转，保证 5 个入口都能上墙。
        let normalPool = Array(features.dropFirst(heroCount)) + normals
        let fallbackPool = normalPool.isEmpty ? tiles : normalPool
        var normalCursor = 0
        var assigned: [WallAssignedTile] = []
        assigned.reserveCapacity(placements.count)

        for (blockPosition, block) in blockKeys.enumerated() {
            guard let blockPlacements = grouped[block] else { continue }
            let order = blockPlacements.indices.sorted { lhs, rhs in
                let l = blockPlacements[lhs]
                let r = blockPlacements[rhs]
                let lArea = l.width * l.height
                let rArea = r.width * r.height
                if lArea != rArea { return lArea > rArea }
                return l.slotIndex < r.slotIndex
            }
            var assignedForBlock = blockPlacements.map { WallAssignedTile(placement: $0, tile: tiles[0]) }
            for (rank, index) in order.enumerated() {
                let tile: WallTile
                if rank == 0 && blockPosition < features.count {
                    tile = features[blockPosition]
                } else {
                    tile = fallbackPool[normalCursor % fallbackPool.count]
                    normalCursor += 1
                }
                assignedForBlock[index] = WallAssignedTile(placement: blockPlacements[index], tile: tile)
            }
            assigned.append(contentsOf: assignedForBlock)
        }
        return assigned
    }
}

// MARK: - 首页墙面内容编排

struct WallHomeFeed: Equatable {
    let tiles: [WallTile]
    let playableSongs: [Song]
}

enum WallHomeBuilder {
    static let maxTiles = 36

    static func build(daily: [Song], recommended: [Song], favoriteSongs: [Song] = [],
                      playlists: [PlaylistSummary], localSongs: [Song], queue: [Song],
                      maxTiles: Int = WallHomeBuilder.maxTiles) -> WallHomeFeed {
        var playable: [Song] = []
        var seenSongs = Set<String>()
        func appendPlayable(_ songs: [Song]) {
            for song in songs where seenSongs.insert(song.uid).inserted {
                playable.append(song)
            }
        }
        appendPlayable(daily)
        appendPlayable(recommended)
        appendPlayable(favoriteSongs)
        appendPlayable(queue)
        appendPlayable(localSongs)

        var tiles: [WallTile] = []
        var usedIds = Set<String>()
        func append(_ tile: WallTile) {
            guard tiles.count < maxTiles, usedIds.insert(tile.id).inserted else { return }
            tiles.append(tile)
        }

        // 1. 固定功能主卡（占据各块最大画框，同时承担页面导航）
        append(WallTile(
            id: "action:favorites",
            kind: .action(.favorites),
            title: FoliaStrings.favorites,
            subtitle: "Folia · 收藏",
            symbol: "heart.fill",
            tintHex: "#F26D8D",
            isFeature: true
        ))
        let dailySource = daily.isEmpty ? recommended : daily
        var uniqueFavoriteSongs: [Song] = []
        var seenFavoriteTileIDs = Set<String>()
        for song in favoriteSongs where seenFavoriteTileIDs.insert(song.uid).inserted {
            uniqueFavoriteSongs.append(song)
        }
        let dailySubtitle: String
        if !dailySource.isEmpty {
            dailySubtitle = "\(dailySource.count) 首 · 每日更新"
        } else if !uniqueFavoriteSongs.isEmpty {
            dailySubtitle = "\(uniqueFavoriteSongs.count) 首 · 收藏精选"
        } else {
            dailySubtitle = "点按刷新"
        }
        append(WallTile(
            id: "action:daily",
            kind: .action(.daily),
            title: FoliaStrings.dailyRecommend,
            subtitle: dailySubtitle,
            coverUrl: dailySource.first?.coverUrl ?? uniqueFavoriteSongs.first?.coverUrl,
            symbol: "sparkles",
            tintHex: nil,
            isFeature: true
        ))

        var uniquePlaylists: [PlaylistSummary] = []
        var seenPlaylistIDs = Set<String>()
        for playlist in playlists where seenPlaylistIDs.insert(playlist.uid).inserted {
            uniquePlaylists.append(playlist)
        }
        append(WallTile(
            id: "action:local",
            kind: .action(.local),
            title: FoliaStrings.library,
            subtitle: localSongs.isEmpty ? "本地曲库" : "\(localSongs.count) 首",
            symbol: "folder.fill",
            tintHex: "#5FB8A6",
            isFeature: true
        ))
        append(WallTile(
            id: "action:playlists",
            kind: .action(.playlists),
            title: FoliaStrings.playlists,
            subtitle: uniquePlaylists.isEmpty ? "全部歌单" : "\(uniquePlaylists.count) 个歌单",
            symbol: "music.note.list",
            tintHex: "#8B7CF6",
            isFeature: true
        ))
        append(WallTile(
            id: "action:search",
            kind: .action(.search),
            title: FoliaStrings.search,
            subtitle: "发现新音乐",
            symbol: "magnifyingglass",
            tintHex: "#F0A45B",
            isFeature: true
        ))

        // 2. 歌单 + 歌曲：有真实封面的优先铺墙，无封面兜底排后面。
        var songOrder: [Song] = []
        var seenSongIDs = Set<String>()
        for song in daily + recommended + favoriteSongs + queue + localSongs
            where seenSongIDs.insert(song.uid).inserted {
            songOrder.append(song)
        }
        let playlistTiles = uniquePlaylists.map(playlistTile)
        let songTiles = songOrder.map(songTile)
        let coverPlaylists = playlistTiles.filter { !($0.coverUrl ?? "").isEmpty }
        let coverSongs = songTiles.filter { !($0.coverUrl ?? "").isEmpty }
        let plainPlaylists = playlistTiles.filter { ($0.coverUrl ?? "").isEmpty }
        let plainSongs = songTiles.filter { ($0.coverUrl ?? "").isEmpty }
        for tile in coverPlaylists + coverSongs + plainPlaylists + plainSongs {
            if tiles.count >= maxTiles { break }
            append(tile)
        }

        return WallHomeFeed(tiles: tiles, playableSongs: playable)
    }

    private static func songTile(_ song: Song) -> WallTile {
        let subtitle: String
        if !song.artistNames.isEmpty {
            subtitle = song.artistNames
        } else if let album = song.album?.name, !album.isEmpty {
            subtitle = album
        } else {
            subtitle = song.source
        }
        return WallTile(
            id: "song:\(song.uid)",
            kind: .song(song),
            title: song.title,
            subtitle: subtitle,
            coverUrl: song.coverUrl,
            symbol: song.source == "local" ? "internaldrive.fill" : "music.note"
        )
    }

    private static func playlistTile(_ playlist: PlaylistSummary) -> WallTile {
        var parts: [String] = []
        if let count = playlist.trackCount { parts.append("\(count) 首") }
        if let creator = playlist.creator, !creator.isEmpty { parts.append(creator) }
        let subtitle = parts.isEmpty ? playlist.source : parts.joined(separator: " · ")
        return WallTile(
            id: "playlist:\(playlist.uid)",
            kind: .playlist(playlist),
            title: playlist.name,
            subtitle: subtitle,
            coverUrl: playlist.coverUrl,
            symbol: "music.note.list"
        )
    }
}