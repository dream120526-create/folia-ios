import XCTest
@testable import Folia

// MARK: - 首页墙（Bravais 样式）布局与内容编排测试
// 模板逐项移植自上游 src/components/wall/blockTemplates.ts，这里锁死：
// 1) 4 套模板各自 12 槽精确铺满 12×8（每格恰覆盖一次、无重叠、无越界）
// 2) 16 种镜像定向仍保持完整铺满
// 3) 坐标/间距/总高度符合 12 列自适应网格
// 4) 主卡优先落入大画框、空画框填满剩余槽位
// 5) 首页内容去重与播放入口顺序正确

final class WallHomeLayoutTests: XCTestCase {

    private func assertCoversBlockExactly(_ slots: [WallSlot], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(slots.count, WallHomeLayout.slotsPerBlock, file: file, line: line)
        var grid = [Int](repeating: 0, count: WallHomeLayout.blockRows * WallHomeLayout.blockColumns)
        for slot in slots {
            XCTAssertGreaterThanOrEqual(slot.col, 0, "col 越界", file: file, line: line)
            XCTAssertGreaterThanOrEqual(slot.row, 0, "row 越界", file: file, line: line)
            XCTAssertGreaterThan(slot.cols, 0, "cols 必须为正", file: file, line: line)
            XCTAssertGreaterThan(slot.rows, 0, "rows 必须为正", file: file, line: line)
            XCTAssertLessThanOrEqual(slot.col + slot.cols, WallHomeLayout.blockColumns, file: file, line: line)
            XCTAssertLessThanOrEqual(slot.row + slot.rows, WallHomeLayout.blockRows, file: file, line: line)
            for row in slot.row..<(slot.row + slot.rows) {
                for col in slot.col..<(slot.col + slot.cols) {
                    grid[row * WallHomeLayout.blockColumns + col] += 1
                }
            }
        }
        XCTAssertTrue(grid.allSatisfy { $0 == 1 }, "每个格子必须恰好被覆盖一次：\(grid)", file: file, line: line)
    }

    // MARK: 模板

    func testFourTemplatesEachExactlyCover12x8() {
        XCTAssertEqual(WallHomeLayout.templates.count, 4)
        for (index, template) in WallHomeLayout.templates.enumerated() {
            XCTAssertEqual(template.count, WallHomeLayout.slotsPerBlock, "templates[\(index)] 槽位数错误")
            assertCoversBlockExactly(template)
        }
    }

    func testTemplateIndexCyclesModuloFourWithPositiveRemainder() {
        XCTAssertEqual(WallHomeLayout.templateIndex(column: 0, row: 0), 0)
        XCTAssertEqual(WallHomeLayout.templateIndex(column: 1, row: 0), 1)
        XCTAssertEqual(WallHomeLayout.templateIndex(column: 2, row: 0), 2)
        XCTAssertEqual(WallHomeLayout.templateIndex(column: 3, row: 0), 3)
        XCTAssertEqual(WallHomeLayout.templateIndex(column: 0, row: 1), 2)
        // 负坐标与 JS `((x % 4) + 4) % 4` 同口径
        XCTAssertEqual(WallHomeLayout.templateIndex(column: -1, row: 0), 3)
    }

    func testReflectionDeterministic() {
        for col in 0..<4 {
            for row in 0..<4 {
                let a = WallHomeLayout.reflection(column: col, row: row)
                let b = WallHomeLayout.reflection(column: col, row: row)
                XCTAssertEqual(a, b)
                XCTAssertTrue((0...3).contains(a))
            }
        }
    }

    func testAllSixteenReflectionsKeepTilingValid() {
        var seenOrientations = Set<String>()
        for col in 0..<4 {
            for row in 0..<4 {
                let template = WallHomeLayout.templateIndex(column: col, row: row)
                let flip = WallHomeLayout.reflection(column: col, row: row)
                seenOrientations.insert("\(template)-\(flip)")
                let slots = WallHomeLayout.slots(column: col, row: row)
                assertCoversBlockExactly(slots)
            }
        }
        // 模板按固定列/行变化，至少应出现多种定向（不是单一模板复制）
        XCTAssertGreaterThanOrEqual(seenOrientations.count, 4)
        XCTAssertTrue(seenOrientations.allSatisfy { key in
            let parts = key.split(separator: "-")
            guard parts.count == 2, let t = Int(parts[0]), let f = Int(parts[1]) else { return false }
            return (0...3).contains(t) && (0...3).contains(f)
        })
    }

    // MARK: 坐标与尺寸

    func testBlockCountCalculationAndCap() {
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 0), 1)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 5), 1)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 12), 1)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 13), 2)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 24), 2)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 25), 3)
        XCTAssertEqual(WallHomeLayout.blockCount(forItemCount: 500), WallHomeLayout.maxBlocks)
    }

    func testPitchAndBlockGeometryForPhoneLandscapeWidth() {
        let width = 800.0
        let pitch = WallHomeLayout.pitch(forWidth: width)
        XCTAssertEqual(pitch, width / 12.0, accuracy: 0.0001)
        XCTAssertEqual(WallHomeLayout.blockHeight(forWidth: width), 8.0 * pitch, accuracy: 0.0001)
        XCTAssertEqual(WallHomeLayout.totalHeight(blockCount: 2, width: width), 16.0 * pitch, accuracy: 0.0001)

        let placements = WallHomeLayout.placements(blockCount: 2, width: width)
        XCTAssertEqual(placements.count, 24)
        XCTAssertEqual(placements.filter { $0.block == 0 }.count, 12)
        XCTAssertEqual(placements.filter { $0.block == 1 }.count, 12)

        let gap = pitch * WallHomeLayout.gapRatio
        for placement in placements {
            XCTAssertGreaterThan(placement.width, 0)
            XCTAssertGreaterThan(placement.height, 0)
            XCTAssertGreaterThanOrEqual(placement.x, 0)
            XCTAssertLessThanOrEqual(placement.x + placement.width, width + 0.0001)
            XCTAssertGreaterThanOrEqual(placement.y, 0)
            XCTAssertLessThanOrEqual(placement.y + placement.height, 16.0 * pitch + 0.0001)
        }

        // 最右侧槽位贴到 contentWidth - gap
        let rightMost = placements.map { $0.x + $0.width }.max() ?? 0
        XCTAssertEqual(rightMost, width - gap, accuracy: 0.0001)
        // 相邻块无缝衔接（上一块底部槽位 y+height = 8*pitch-gap，下一块从 8*pitch 起，间隙正好 gap）
        let lastBottom = placements.filter { $0.block == 0 }.map { $0.y + $0.height }.max() ?? 0
        XCTAssertEqual(lastBottom, WallHomeLayout.blockHeight(forWidth: width) - gap, accuracy: 0.0001)
        let nextTop = placements.filter { $0.block == 1 }.map(\.y).min() ?? 0
        XCTAssertEqual(nextTop, WallHomeLayout.blockHeight(forWidth: width), accuracy: 0.0001)
    }

    func testPlacementsDoNotOverlapWithinBlock() {
        let width = 800.0
        let placements = WallHomeLayout.placements(blockCount: 1, width: width)
        for i in 0..<placements.count {
            for j in (i + 1)..<placements.count {
                let a = placements[i]
                let b = placements[j]
                let overlapX = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
                let overlapY = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
                XCTAssertFalse(overlapX > 0.0001 && overlapY > 0.0001,
                               "槽位 \(a.slotIndex) 与 \(b.slotIndex) 重叠：\(a) / \(b)")
            }
        }
    }

    // MARK: 卡片分配

    func testMobilePitchKeepsDesktopScaleInsteadOfSqueezing12Columns() {
        // 横屏 iPhone（安全区约 734×372）：一屏约 5.8 列 × 5.2 行，格子 ≈ 71pt，块宽 12 列 > 屏幕宽。
        let landscape = WallHomeLayout.mobilePitch(viewportWidth: 734, viewportHeight: 372)
        XCTAssertEqual(landscape, 372.0 / 5.2, accuracy: 0.01)
        XCTAssertGreaterThan(landscape, 60)
        let blockWidth = 12.0 * landscape
        XCTAssertGreaterThan(blockWidth, 734, "12 列块必须比屏幕宽，靠二维拖动浏览，不能把 12 列压进一屏")
        // 竖屏 / 极小窗口也不允许格子塌到 30pt 缩略图。
        XCTAssertGreaterThanOrEqual(WallHomeLayout.mobilePitch(viewportWidth: 393, viewportHeight: 700), 58)
        XCTAssertGreaterThanOrEqual(WallHomeLayout.mobilePitch(viewportWidth: 320, viewportHeight: 240), 58)
    }

    func testGridPlacementsTile2x2BlocksWithoutHolesOrOverlap() {
        let pitch = 72.0
        let placements = WallHomeLayout.gridPlacements(blocksWide: 2, blocksHigh: 2, pitch: pitch)
        XCTAssertEqual(placements.count, 48)
        XCTAssertEqual(Set(placements.map(\.block)), Set([0, 1, 2, 3]))
        for block in 0..<4 {
            XCTAssertEqual(placements.filter { $0.block == block }.count, 12)
        }
        let size = WallHomeLayout.gridSize(blocksWide: 2, blocksHigh: 2, pitch: pitch)
        XCTAssertEqual(size.width, 24.0 * pitch, accuracy: 0.001)
        XCTAssertEqual(size.height, 16.0 * pitch, accuracy: 0.001)

        let gap = pitch * WallHomeLayout.gapRatio
        for p in placements {
            XCTAssertGreaterThan(p.width, 0)
            XCTAssertGreaterThan(p.height, 0)
            XCTAssertGreaterThanOrEqual(p.x, 0)
            XCTAssertGreaterThanOrEqual(p.y, 0)
            XCTAssertLessThanOrEqual(p.x + p.width, size.width + 0.001)
            XCTAssertLessThanOrEqual(p.y + p.height, size.height + 0.001)
        }
        // 同一块内任意两槽不重叠。
        for block in 0..<4 {
            let items = placements.filter { $0.block == block }
            for i in 0..<items.count {
                for j in (i + 1)..<items.count {
                    let a = items[i], b = items[j]
                    let overlapX = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
                    let overlapY = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
                    XCTAssertFalse(overlapX > 0.001 && overlapY > 0.001, "块 \(block) 槽位重叠")
                }
            }
        }
        // 相邻块之间只有 gap，不缺列/缺行。
        let rightEdgeOfFirstBlockColumn = placements.filter { $0.block == 0 || $0.block == 2 }.map { $0.x + $0.width }.max() ?? 0
        XCTAssertEqual(rightEdgeOfFirstBlockColumn, 12.0 * pitch - gap, accuracy: 0.001)
        let leftEdgeOfSecondBlockColumn = placements.filter { $0.block == 1 || $0.block == 3 }.map(\.x).min() ?? 0
        XCTAssertEqual(leftEdgeOfSecondBlockColumn, 12.0 * pitch, accuracy: 0.001)
    }

    // MARK: 卡片分配（全槽位铺满，无空画框）

    func testAssignGridFillsEverySlotAndPlacesFeaturesInHeroSlots() {
        let pitch = 72.0
        let placements = WallHomeLayout.gridPlacements(blocksWide: 2, blocksHigh: 2, pitch: pitch)
        // assignGrid 是通用布局函数：即使调用方显式提供功能主卡，也应稳定分配；
        // 首页 Builder 是否生成功能卡由独立的内容编排测试约束。
        let featureTiles = ["favorites", "daily", "local", "search"].map {
            WallTile(id: "action:\($0)", kind: .action(.search), title: $0, subtitle: nil, isFeature: true)
        }
        let normalTiles = (0..<8).map {
            WallTile(id: "song:test:\($0)", kind: .action(.search), title: "歌曲 \($0)", subtitle: nil)
        }
        let assigned = WallHomeLayout.assignGrid(tiles: featureTiles + normalTiles, to: placements)
        XCTAssertEqual(assigned.count, placements.count)
        XCTAssertEqual(assigned.compactMap(\.tile).count, placements.count, "墙面不允许出现空画框")
        // 每块最大槽位放一个功能主卡，且 4 个块拿到 4 张不同主卡。
        for block in 0..<4 {
            let entries = assigned.filter { $0.placement.block == block }
            let hero = entries.max {
                ($0.placement.width * $0.placement.height) < ($1.placement.width * $1.placement.height)
            }
            XCTAssertEqual(hero?.tile?.isFeature, true, "块 \(block) 最大槽位应放功能主卡")
        }
        let heroIds = Set((0..<4).compactMap { block in
            assigned.filter { $0.placement.block == block }.max {
                ($0.placement.width * $0.placement.height) < ($1.placement.width * $1.placement.height)
            }?.tile?.id
        })
        XCTAssertEqual(heroIds.count, 4)
        // 第 4 张功能卡（搜索）也必须在墙面上出现。
        XCTAssertTrue(assigned.contains { $0.tile?.id == "action:search" })
        // 每张分配记录的几何信息来自原 placement。
        for entry in assigned {
            XCTAssertTrue(placements.contains(entry.placement))
        }
    }

    func testAssignGridCyclesSparseTilesWithoutEmptySlots() {
        let placements = WallHomeLayout.gridPlacements(blocksWide: 2, blocksHigh: 2, pitch: 72)
        let tiles = (0..<3).map { index in
            WallTile(id: "tile:\(index)", kind: .action(.search), title: "标题 \(index)", subtitle: nil)
        }
        let assigned = WallHomeLayout.assignGrid(tiles: tiles, to: placements)
        XCTAssertEqual(assigned.count, 48)
        XCTAssertTrue(assigned.allSatisfy { $0.tile != nil })
        XCTAssertEqual(Set(assigned.compactMap { $0.tile?.id }), Set(tiles.map(\.id)))
    }

    // MARK: 首页内容编排

    private func makeSong(source: String, id: String, title: String, cover: String? = nil) -> Song {
        Song(source: source, id: id, title: title,
             artists: [ArtistRef(id: "artist-\(id)", name: "歌手 \(id)")],
             album: AlbumRef(id: "album-\(id)", name: "专辑 \(id)"),
             coverUrl: cover)
    }

    func testBuilderDeduplicatesSongsAndPlaylistsWithoutFeatureCards() {
        let s1 = makeSong(source: "netease", id: "1", title: "每日一", cover: "https://example.com/1.jpg")
        let s2 = makeSong(source: "netease", id: "2", title: "推荐二", cover: "https://example.com/2.jpg")
        let s3 = makeSong(source: "local", id: "3", title: "本地三")
        let s4 = makeSong(source: "qq", id: "4", title: "最近四")
        let p1 = PlaylistSummary(source: "netease", id: "p1", name: "歌单一", coverUrl: "https://example.com/p1.jpg", trackCount: 12, creator: "小明")
        let p2 = PlaylistSummary(source: "qq", id: "p2", name: "歌单二", trackCount: 3, creator: nil)

        let feed = WallHomeBuilder.build(
            daily: [s1],
            recommended: [s1, s2],
            playlists: [p1, p1, p2],
            localSongs: [s3],
            queue: [s2, s4]
        )

        XCTAssertEqual(feed.tiles.first?.id, "song:netease:1")
        XCTAssertEqual(feed.tiles.first?.coverUrl, s1.coverUrl)
        XCTAssertFalse(feed.tiles.contains { $0.id.hasPrefix("action:") }, "Bravais 首页不生成纯色功能大卡")
        XCTAssertTrue(feed.tiles.allSatisfy { !$0.isFeature })
        XCTAssertEqual(feed.tiles.first?.badge, "01")

        // 歌单去重
        XCTAssertEqual(feed.tiles.filter { $0.id == "playlist:netease:p1" }.count, 1)
        XCTAssertEqual(feed.tiles.filter { $0.id == "playlist:qq:p2" }.count, 1)
        // 歌曲去重（s1 在 daily+recommended 各一次；s2 在 recommended+queue 各一次）
        XCTAssertEqual(feed.tiles.filter { $0.id == "song:netease:1" }.count, 1)
        XCTAssertEqual(feed.tiles.filter { $0.id == "song:netease:2" }.count, 1)
        XCTAssertEqual(feed.tiles.filter { $0.id == "song:qq:4" }.count, 1)
        XCTAssertEqual(feed.tiles.filter { $0.id == "song:local:3" }.count, 1)

        // 所有 tile id 唯一
        let ids = feed.tiles.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertLessThanOrEqual(feed.tiles.count, WallHomeBuilder.maxTiles)

        // 可播放队列按 daily → recommended → queue → local 去重保序
        XCTAssertEqual(feed.playableSongs.map(\.uid), ["netease:1", "netease:2", "qq:4", "local:3"])

        // 歌单副标题格式「N 首 · 创作者」
        let playlistTile = feed.tiles.first { $0.id == "playlist:netease:p1" }
        XCTAssertEqual(playlistTile?.title, "歌单一")
        XCTAssertEqual(playlistTile?.subtitle, "12 首 · 小明")
        XCTAssertEqual(feed.tiles.first { $0.id == "playlist:qq:p2" }?.subtitle, "3 首")

        // 歌曲副标题是歌手名
        XCTAssertEqual(feed.tiles.first { $0.id == "song:netease:1" }?.subtitle, "歌手 1")
        XCTAssertEqual(feed.tiles.first { $0.id == "song:netease:1" }?.kind, .song(s1))
    }

    func testBuilderWithNoContentReturnsEmptyFeedInsteadOfFakeFeatureCards() {
        let feed = WallHomeBuilder.build(daily: [], recommended: [], playlists: [], localSongs: [], queue: [])
        XCTAssertTrue(feed.tiles.isEmpty)
        XCTAssertTrue(feed.playableSongs.isEmpty)
    }

    func testBuilderAddsFavoriteSongsToWallAndPlayableQueue() {
        let f1 = makeSong(source: "apple-music", id: "f1", title: "收藏一", cover: "https://example.com/f1.jpg")
        let f2 = makeSong(source: "apple-music", id: "f2", title: "收藏二", cover: "https://example.com/f2.jpg")
        let feed = WallHomeBuilder.build(
            daily: [], recommended: [], favoriteSongs: [f1, f2, f1],
            playlists: [], localSongs: [], queue: []
        )
        XCTAssertTrue(feed.playableSongs.map(\.uid).contains("apple-music:f1"))
        XCTAssertTrue(feed.playableSongs.map(\.uid).contains("apple-music:f2"))
        XCTAssertEqual(feed.tiles.filter { $0.id == "song:apple-music:f1" }.count, 1)
        XCTAssertEqual(feed.tiles.first { $0.id == "song:apple-music:f2" }?.coverUrl, "https://example.com/f2.jpg")
        // 收藏歌曲本身就是墙面内容，不再额外生成「每日推荐」功能卡。
        XCTAssertEqual(feed.tiles.map(\.id), ["song:apple-music:f1", "song:apple-music:f2"])
        XCTAssertEqual(feed.tiles.map(\.badge), ["01", "02"])
    }

    func testBuilderPrioritizesTilesWithRealCovers() {
        let noCover = makeSong(source: "qq", id: "n1", title: "无封面")
        let withCover = makeSong(source: "qq", id: "c1", title: "有封面", cover: "https://example.com/c1.jpg")
        let feed = WallHomeBuilder.build(
            daily: [noCover], recommended: [withCover], playlists: [], localSongs: [], queue: []
        )
        let ids = feed.tiles.map(\.id)
        let coverIndex = ids.firstIndex(of: "song:qq:c1") ?? Int.max
        let plainIndex = ids.firstIndex(of: "song:qq:n1") ?? Int.min
        XCTAssertLessThan(coverIndex, plainIndex, "有真实封面的卡片应优先上墙")
        // 播放队列仍保持日推 → 推荐的原始顺序。
        XCTAssertEqual(feed.playableSongs.map(\.uid), ["qq:n1", "qq:c1"])
    }

    func testBuilderRespectsMaxTilesCap() {
        let songs = (0..<50).map { makeSong(source: "netease", id: "\($0)", title: "歌曲 \($0)") }
        let feed = WallHomeBuilder.build(daily: songs, recommended: [], playlists: [], localSongs: [], queue: [], maxTiles: 10)
        XCTAssertEqual(feed.tiles.count, 10)
        XCTAssertEqual(feed.tiles[0].id, "song:netease:0")
        XCTAssertEqual(feed.tiles[9].id, "song:netease:9")
        XCTAssertEqual(feed.tiles.map(\.badge), (1...10).map { String(format: "%02d", $0) })
        // 被 maxTiles 截断的歌曲仍保留在可播放队列中，播放完整列表不受墙上数量限制
        XCTAssertEqual(feed.playableSongs.count, 50)
    }

    func testBuilderUsesRecommendedSongWhenDailyEmpty() {
        let s = makeSong(source: "qq", id: "9", title: "推荐", cover: "https://example.com/r.jpg")
        let feed = WallHomeBuilder.build(daily: [], recommended: [s], playlists: [], localSongs: [], queue: [])
        XCTAssertEqual(feed.tiles.count, 1)
        XCTAssertEqual(feed.tiles.first?.id, "song:qq:9")
        XCTAssertEqual(feed.tiles.first?.coverUrl, "https://example.com/r.jpg")
        XCTAssertEqual(feed.tiles.first?.subtitle, "歌手 9")
        XCTAssertEqual(feed.tiles.first?.badge, "01")
    }
}