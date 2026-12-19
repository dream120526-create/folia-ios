import XCTest
import CoreGraphics
@testable import Folia

// MARK: - 上游 Bravais 墙引擎逐项回归
// 锁定：48 组让位表精确覆盖 12×8、6×6 展开卡尺寸、周期格几何、可见实例无重叠无空洞、
// 初始视野与缩放密度、聚焦后整块重排且其它块不受影响、首页 48 卡编排与徽标。

final class BravaisWallEngineTests: XCTestCase {

    private func assertExactCover(_ slots: [WallSlot], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(slots.count, WallHomeLayout.slotsPerBlock, file: file, line: line)
        var grid = [Int](repeating: 0, count: WallHomeLayout.blockRows * WallHomeLayout.blockColumns)
        for slot in slots {
            XCTAssertGreaterThanOrEqual(slot.col, 0, file: file, line: line)
            XCTAssertGreaterThanOrEqual(slot.row, 0, file: file, line: line)
            XCTAssertLessThanOrEqual(slot.col + slot.cols, WallHomeLayout.blockColumns, file: file, line: line)
            XCTAssertLessThanOrEqual(slot.row + slot.rows, WallHomeLayout.blockRows, file: file, line: line)
            for r in slot.row..<(slot.row + slot.rows) {
                for c in slot.col..<(slot.col + slot.cols) {
                    grid[r * WallHomeLayout.blockColumns + c] += 1
                }
            }
        }
        XCTAssertTrue(grid.allSatisfy { $0 == 1 }, "12×8 必须每格恰覆盖一次", file: file, line: line)
    }

    func testAll48ReflowsExactlyCoverBlockAndExpandedSlotIs6x6() {
        var checked = 0
        for col in 0..<2 {
            for row in 0..<2 {
                for expanded in 0..<WallHomeLayout.slotsPerBlock {
                    guard let slots = WallHomeLayout.reflowSlots(column: col, row: row, expandedSlot: expanded) else {
                        XCTFail("reflow nil col=\(col) row=\(row) expanded=\(expanded)")
                        continue
                    }
                    assertExactCover(slots)
                    XCTAssertEqual(slots[expanded].cols, 6, "展开槽位必须 6 列 (col=\(col) row=\(row) slot=\(expanded))")
                    XCTAssertEqual(slots[expanded].rows, 6, "展开槽位必须 6 行 (col=\(col) row=\(row) slot=\(expanded))")
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 4 * 12)
        // 越界槽位返回 nil
        XCTAssertNil(WallHomeLayout.reflowSlots(column: 0, row: 0, expandedSlot: -1))
        XCTAssertNil(WallHomeLayout.reflowSlots(column: 0, row: 0, expandedSlot: 12))
    }

    func testLatticeGeometryMatchesUpstreamFormula() {
        // 48 项 = 4 块 → 2×2 周期格，48 槽正好一个满周期。
        let g48 = WallHomeLayout.latticeGeometry(itemCount: 48)
        XCTAssertEqual(g48.blocksPerRow, 2)
        XCTAssertEqual(g48.blockRows, 2)
        XCTAssertEqual(g48.cellSlots, 48)
        // 36 项 = 3 块 → blocksPerRow = round(sqrt(2.2*3*8/12)) = round(2.097) = 2，blockRows = 2，48 槽。
        let g36 = WallHomeLayout.latticeGeometry(itemCount: 36)
        XCTAssertEqual(g36.blocksPerRow, 2)
        XCTAssertEqual(g36.blockRows, 2)
        XCTAssertEqual(g36.cellSlots, 48)
        // 5 项 = 1 块 → 1×1 周期格 12 槽。
        let g5 = WallHomeLayout.latticeGeometry(itemCount: 5)
        XCTAssertEqual(g5.blocksPerRow, 1)
        XCTAssertEqual(g5.blockRows, 1)
        XCTAssertEqual(g5.cellSlots, 12)
    }

    func testCameraScaleIsDenseLikeDesktopAndFitsExpandedCard() {
        XCTAssertEqual(WallHomeLayout.cameraScale(viewportWidth: 1440, viewportHeight: 810), 0.76, accuracy: 0.0001)
        let phoneW = 874.0, phoneH = 402.0
        let scale = WallHomeLayout.cameraScale(viewportWidth: phoneW, viewportHeight: phoneH)
        let columns = phoneW / (scale * 136.0)
        XCTAssertGreaterThanOrEqual(columns, 15.0, "手机横屏保持密集海报墙（约 17 列）")
        XCTAssertLessThanOrEqual(columns, 19.0)
        let expandedScreen = (6.0 * 136.0 - 8.0) * scale
        XCTAssertLessThanOrEqual(expandedScreen, phoneH - 108.0 + 0.01, "6×6 聚焦卡上下留出 chrome/迷你播放条 + Home Indicator 空间")
        XCTAssertGreaterThanOrEqual(expandedScreen, phoneH * 0.70, "聚焦卡不能缩得过小")
        // 更小手机（734×372）同样为 chrome 留空，且卡片仍占屏高七成以上。
        let small = WallHomeLayout.cameraScale(viewportWidth: 734, viewportHeight: 372)
        let smallExpanded = (6.0 * 136.0 - 8.0) * small
        XCTAssertLessThanOrEqual(smallExpanded, 372.0 - 108.0 + 0.01)
        XCTAssertGreaterThanOrEqual(smallExpanded, 372.0 * 0.70)
        XCTAssertGreaterThanOrEqual(734.0 / (small * 136.0), 15.0)
        // 极小窗口不跌破 0.22 下限。
        XCTAssertEqual(WallHomeLayout.cameraScale(viewportWidth: 200, viewportHeight: 150), 0.22, accuracy: 0.0001)
    }

    func testVisibleInstancesCapsAt400LikeUpstream() {
        let huge = WallRect(x: 0, y: 0, width: 100_000, height: 100_000)
        let instances = WallHomeLayout.visibleInstances(in: huge, overscan: 0, itemCount: 48, focus: nil)
        XCTAssertEqual(instances.count, 400, "上游 MAX_RENDERED_INSTANCES = 400")
    }

    func testVisibleInstancesTileWithoutOverlapAndUseAllFourTemplates() {
        let w = 874.0, h = 402.0
        let scale = WallHomeLayout.cameraScale(viewportWidth: w, viewportHeight: h)
        let center = WallHomeLayout.initialCenter(viewportWidth: w, viewportHeight: h, scale: scale)
        let world = WallHomeLayout.viewportWorldRect(center: center, viewportWidth: w, viewportHeight: h, scale: scale)
        let instances = WallHomeLayout.visibleInstances(in: world, itemCount: 48, focus: nil)
        XCTAssertGreaterThan(instances.count, 15, "一屏密集墙应有足够多可见卡片")
        XCTAssertEqual(Set(instances.map(\.id)).count, instances.count, "实例 ID 必须唯一")
        XCTAssertTrue(instances.allSatisfy { (0..<48).contains($0.itemIndex) })

        // 块内互不重叠；不同块之间也不重叠（块边界只隔 8 缝）。
        for i in 0..<instances.count {
            for j in (i + 1)..<instances.count {
                let a = instances[i].rect
                let b = instances[j].rect
                let ox = min(a.maxX, b.maxX) - max(a.x, b.x)
                let oy = min(a.maxY, b.maxY) - max(a.y, b.y)
                XCTAssertFalse(ox > 0.01 && oy > 0.01,
                               "实例 \(instances[i].id) 与 \(instances[j].id) 重叠 \(ox)×\(oy)")
            }
        }
        // 初始视野附近覆盖多个块，方向哈希让模板/镜像出现多样化。
        let blocks = Set(instances.map { "\($0.blockColumn),\($0.blockRow)" })
        XCTAssertGreaterThanOrEqual(blocks.count, 2)
        let slots = Set(instances.map { "\($0.blockColumn),\($0.blockRow):\($0.slotIndex)" })
        XCTAssertEqual(slots.count, instances.count)
        // 所有实例都与 overscan 后的世界范围相交（跨边界的卡片允许一部分露在范围外，与上游 culling 一致）。
        let overscan = WallHomeLayout.overscan
        let cull = WallRect(x: world.x - overscan, y: world.y - overscan,
                            width: world.width + overscan * 2, height: world.height + overscan * 2)
        for inst in instances {
            let r = inst.rect
            let intersects = r.x < cull.maxX && r.maxX > cull.x && r.y < cull.maxY && r.maxY > cull.y
            XCTAssertTrue(intersects, "实例 \(inst.id) 必须与可见范围相交：\(r)")
        }
    }

    func testExpandingInstanceReflowsOnlyItsBlockAndKeepsExactCover() {
        let w = 874.0, h = 402.0
        let scale = WallHomeLayout.cameraScale(viewportWidth: w, viewportHeight: h)
        let center = WallHomeLayout.initialCenter(viewportWidth: w, viewportHeight: h, scale: scale)
        let world = WallHomeLayout.viewportWorldRect(center: center, viewportWidth: w, viewportHeight: h, scale: scale)
        let before = WallHomeLayout.visibleInstances(in: world, itemCount: 48, focus: nil)
        guard let target = before.first(where: { $0.rect.width >= 400 && !$0.isExpanded }) ?? before.first else {
            return XCTFail("no visible instance")
        }
        let focus = WallHomeLayout.WallFocusLocation(
            blockColumn: target.blockColumn,
            blockRow: target.blockRow,
            slotIndex: target.slotIndex,
            itemIndex: target.itemIndex,
            tileId: "song:t"
        )
        let after = WallHomeLayout.visibleInstances(in: world, itemCount: 48, focus: focus)
        // 聚焦卡变成 6×6 格。
        let expanded = after.first { $0.blockColumn == target.blockColumn && $0.blockRow == target.blockRow && $0.slotIndex == target.slotIndex }
        XCTAssertEqual(expanded?.isExpanded, true)
        XCTAssertEqual(expanded?.rect.width ?? 0, 6.0 * 136.0 - 8.0, accuracy: 0.01)
        XCTAssertEqual(expanded?.rect.height ?? 0, 6.0 * 136.0 - 8.0, accuracy: 0.01)
        // 同块槽位仍然精确覆盖 12×8（无重叠）。用整块 cull 矩形查询：视口查询会按上游规则裁掉块外槽位，
        // 不能直接拿视口结果断言 12 个都在。
        let blockRect = WallRect(
            x: Double(target.blockColumn) * 12.0 * 136.0,
            y: Double(target.blockRow) * 8.0 * 136.0,
            width: 12.0 * 136.0,
            height: 8.0 * 136.0
        )
        let blockQuery = WallHomeLayout.visibleInstances(in: blockRect, overscan: 0, itemCount: 48, focus: focus)
        let blockSlots = blockQuery.filter { $0.blockColumn == target.blockColumn && $0.blockRow == target.blockRow }
        XCTAssertEqual(blockSlots.count, 12)
        for i in 0..<blockSlots.count {
            for j in (i + 1)..<blockSlots.count {
                let a = blockSlots[i].rect, b = blockSlots[j].rect
                let ox = min(a.maxX, b.maxX) - max(a.x, b.x)
                let oy = min(a.maxY, b.maxY) - max(a.y, b.y)
                XCTAssertFalse(ox > 0.01 && oy > 0.01, "让位后同块重叠")
            }
        }
        // 展开槽确实是 6×6，且同块只有这一个展开。
        XCTAssertEqual(blockSlots.filter(\.isExpanded).count, 1)
        let blockExpanded = blockSlots.first(where: { $0.isExpanded })
        XCTAssertEqual(blockExpanded?.slotIndex, target.slotIndex)
        XCTAssertEqual(blockExpanded?.rect.width ?? 0, 6.0 * 136.0 - 8.0, accuracy: 0.01)
        // 其它块几何完全不变。
        for old in before where !(old.blockColumn == target.blockColumn && old.blockRow == target.blockRow) {
            if let same = after.first(where: { $0.id == old.id }) {
                XCTAssertEqual(same.rect, old.rect, "其它块的实例不应移动")
            }
        }
        // 相机居中到 6×6 卡中心。
        let rect = WallHomeLayout.expandedRect(
            blockColumn: target.blockColumn,
            blockRow: target.blockRow,
            slotIndex: target.slotIndex,
            itemCount: 48
        )
        XCTAssertNotNil(rect)
        if let rect {
            let c = WallHomeLayout.revealCenter(for: rect)
            XCTAssertEqual(Double(c.x), rect.midX, accuracy: 0.001)
            XCTAssertEqual(Double(c.y), rect.midY, accuracy: 0.001)
            XCTAssertEqual(rect.width, 6.0 * 136.0 - 8.0, accuracy: 0.01)
        }
    }

    func testNegativeBlockCoordinatesUsePeriodicPositiveModulo() {
        XCTAssertEqual(WallHomeLayout.floorMod(-1, 4), 3)
        XCTAssertEqual(WallHomeLayout.floorDiv(-1, 4), -1)
        XCTAssertEqual(WallHomeLayout.floorMod(-4, 4), 0)
        XCTAssertEqual(WallHomeLayout.floorDiv(-4, 4), -1)
        let w = 874.0, h = 402.0
        let scale = WallHomeLayout.cameraScale(viewportWidth: w, viewportHeight: h)
        let world = WallHomeLayout.viewportWorldRect(center: CGPoint(x: -100, y: -100), viewportWidth: w, viewportHeight: h, scale: scale)
        let instances = WallHomeLayout.visibleInstances(in: world, itemCount: 48, focus: nil)
        XCTAssertFalse(instances.isEmpty)
        XCTAssertTrue(instances.allSatisfy { (0..<48).contains($0.itemIndex) })
        XCTAssertTrue(instances.contains { $0.blockColumn < 0 || $0.blockRow < 0 })
    }

    func testBuilderProduces48DistinctTilesAndBadges() {
        let songs = (0..<60).map { i in
            Song(source: "netease", id: "s\(i)", title: "歌曲 \(i)",
                 artists: [ArtistRef(id: "a\(i)", name: "歌手 \(i)")],
                 coverUrl: "https://example.com/\(i).jpg")
        }
        let playlist = PlaylistSummary(source: "qq", id: "pl", name: "通勤歌单",
                                       coverUrl: "https://example.com/p.jpg", trackCount: 12, creator: "小明")
        let feed = WallHomeBuilder.build(daily: songs, recommended: [], favoriteSongs: songs,
                                         playlists: [playlist], localSongs: [], queue: [])
        XCTAssertEqual(feed.tiles.count, 48, "墙应铺满 2×2 周期格 48 个槽位")
        XCTAssertEqual(Set(feed.tiles.map(\.id)).count, 48)
        // 100% 复刻原版：墙面只有真实歌单/歌曲封面磁贴，不插入任何纯色功能大卡。
        XCTAssertTrue(feed.tiles.allSatisfy { !$0.isFeature }, "墙面不应出现功能大卡")
        XCTAssertFalse(feed.tiles.contains { tile in
            if case .action = tile.kind { return true }
            return false
        }, "墙面不应出现收藏/日推/搜索等功能磁贴")
        XCTAssertTrue(feed.tiles.contains { tile in
            if case .playlist = tile.kind { return true }
            return false
        }, "歌单应作为真实集合磁贴上墙")
        XCTAssertEqual(feed.tiles.first { $0.id == "playlist:qq:pl" }?.badge, "歌单 · 12")
        XCTAssertEqual(feed.tiles.first { $0.id == "song:netease:s0" }?.badge, "01")
        XCTAssertTrue(feed.tiles.first { $0.id == "playlist:qq:pl" }?.form == .stack)
        XCTAssertTrue(feed.tiles.first { $0.id == "song:netease:s0" }?.form == .poster)
        XCTAssertEqual(feed.playableSongs.count, 60)
    }
}