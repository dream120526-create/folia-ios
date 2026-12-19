import XCTest

/// 真·模拟器 UI 回归：验证「墙上卡片可点 → 6×6 就地展开 → 播放键可点 → 播放页打开 → 返回后迷你播放条在 → 加入队列生效」。
/// 使用 `-uiTestSeedWall` 启动参数注入 30 首种子歌曲 + 2 个歌单（不触网、不依赖账号）。
final class FoliaWallUITests: XCTestCase {

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWallTileTapExpandsTo6x6AndPlayButtonOpensPlayer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedWall"]
        app.launch()

        // 首屏音乐墙：种子第一首歌磁贴（模板 0 第 7 槽 3×2）必须可见可点。
        let songTile = app.buttons["wall-tile-song:ui-seed:s0"].firstMatch
        XCTAssertTrue(songTile.waitForExistence(timeout: 12), "首屏应渲染出种子歌曲磁贴")
        XCTAssertTrue(songTile.isHittable, "歌曲磁贴必须可命中")
        attachScreenshot("01-wall-initial")

        // 单击歌曲：就地展开为 6×6 聚焦卡，周围卡片让位。
        songTile.tap()
        let playButton = app.buttons["wall-focus-play"].firstMatch
        XCTAssertTrue(playButton.waitForExistence(timeout: 4), "单击歌曲后应就地展开聚焦卡并出现播放键")
        XCTAssertTrue(playButton.isHittable, "聚焦卡播放键必须可点击")
        attachScreenshot("02-focus-expanded-6x6")

        // 点聚焦卡播放键：立刻打开全屏播放页。
        playButton.tap()
        let close = app.buttons["player-close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "点播放键必须打开播放页")
        let playerTitle = app.staticTexts["player-title"].firstMatch
        if playerTitle.waitForExistence(timeout: 2) {
            XCTAssertTrue(playerTitle.label.contains("雨爱"), "播放页应显示被点的歌曲《雨爱》，实际：\(playerTitle.label)")
        }
        attachScreenshot("03-player-opened-from-wall")

        // 关闭播放页：回到墙，底部出现迷你播放条（证明播放状态真实写入 PlaybackBridge）。
        close.tap()
        let miniBar = app.buttons["wall-mini-player"].firstMatch
        XCTAssertTrue(miniBar.waitForExistence(timeout: 6), "返回墙后应出现迷你播放条")
        attachScreenshot("04-wall-after-player-close")

        // 聚焦卡仍在：测试「加入队列」按钮可点且状态切换为“已在队列”。
        let enqueue = app.buttons["wall-focus-enqueue"].firstMatch
        if enqueue.waitForExistence(timeout: 3) {
            enqueue.tap()
            let queued = NSPredicate(format: "label CONTAINS %@", "已在队列")
            expectation(for: queued, evaluatedWith: enqueue, handler: nil)
            waitForExpectations(timeout: 4)
            attachScreenshot("05-wall-enqueued")
        }

        // 迷你播放条也可点：再次打开播放页。
        miniBar.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6), "点迷你播放条应重新打开播放页")
        close.tap()
    }

    func testWallTopChromeButtonsRespond() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedWall"]
        app.launch()

        let refresh = app.buttons["wall-tool-refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 12))
        let search = app.buttons["wall-tool-search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertTrue(search.isHittable)

        search.tap()
        // 搜索 tab 的输入框/标题会出现；只要首页 chrome 消失或搜索页出现控件即可。
        let searchField = app.textFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "顶部搜索按钮应能切到搜索页")
        attachScreenshot("06-search-tab-opened")
    }
}