import XCTest
import CoreGraphics

/// 真·模拟器 UI 回归（-uiTestSeedWall：30 首本地静音 WAV 种子 + 2 歌单，不触网、不依赖账号）：
/// 1) 墙上卡片可点 → 6×6 就地展开（卡片尺寸/安全区断言）→ 加入队列生效 → 播放键可点且只开始播放不自动跳页
///    → 当前曲出现「进入播放页」键 → 进入播放页显示《雨爱》→ 返回后迷你播放条可再次打开播放页 → 关闭按钮可收起聚焦卡；
/// 2) 双击歌曲磁贴直接播放；
/// 3) 顶部刷新/搜索/设置 chrome 按钮可响应。
final class FoliaWallUITests: XCTestCase {

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchApp() -> XCUIApplication {
        // 音乐墙按手机横屏校准（6×6 聚焦卡约 285pt，完整落在屏幕内）；先切横屏再拉起 App。
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedWall"]
        // 舞台常驻动画让 XCTest 一次点击的 idle 等待常达 5–10 秒（> 4 秒自动隐藏）。
        // 测试进程里让「点舞台唤回 chrome」之后保持显示，才能验证唤回→点关闭这条链路。
        app.launchEnvironment["FOLIA_UI_TEST_HOLD_REVEALED_CHROME"] = "1"
        app.launch()
        // 个别模拟器不会在启动前应用方向，启动后兜底再转一次并等待窗口变横。
        let window = app.windows.firstMatch
        if window.waitForExistence(timeout: 10), window.frame.width < window.frame.height {
            XCUIDevice.shared.orientation = .landscapeLeft
            let deadline = Date().addingTimeInterval(6)
            while window.frame.width < window.frame.height && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.15)
            }
        }
        return app
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// chrome 可见判定：播放页 chrome 自动隐藏时是 opacity 0，SwiftUI 会同时撤掉无障碍 frame
    /// （XCTest 读到 `{{inf, inf}, {0, 0}}`，此时访问 isHittable 会直接报错），所以只看 frame 是否有限。
    private var chromeFrameValid: NSPredicate {
        NSPredicate(format: "frame.minX < 100000 AND frame.minY < 100000 AND frame.width > 0 AND frame.height > 0")
    }

    /// 轮询元素 frame 是否有效。
    /// 之前用 XCTNSPredicateExpectation("frame.minX < ...") 判定，实测 chrome 已显示（DEBUG 状态 c=1、
    /// 元素树里 player-close frame 为有效非零矩形）时谓词仍一直判 false，改成直接读 frame 轮询。
    /// 播放页 chrome 可见性（DEBUG 状态文本）：c=1 可见、c=0 已隐藏。
    private func chromeState(_ app: XCUIApplication) -> String {
        let dbg = app.staticTexts["player-debug-state"].firstMatch
        return dbg.exists ? dbg.label : "missing"
    }

    private func waitForChrome(_ app: XCUIApplication, visible: Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let s = chromeState(app)
            if visible ? s.contains("c=1") : s.contains("c=0") { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    private func waitForValidFrame(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists {
                let f = element.frame
                if f.minX.isFinite, f.minY.isFinite, f.width > 0, f.height > 0,
                   f.minX < 100000, f.minY < 100000 {
                    return true
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    /// 轮询直到元素消失。实测 XCTNSPredicateExpectation(object: XCUIElement, "exists == false")
    /// 会在元素已消失后仍超时（DBG close tap done: exists=false 但等待失败），改为自己读 exists 轮询。
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !element.exists { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    /// 轮询直到元素 label 包含指定文本（同样避开 XCTNSPredicateExpectation 的不稳定表现）。
    private func waitForLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, element.label.contains(text) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    /// 播放页 chrome 4 秒自动隐藏：若关闭按钮已淡出（frame 无效），点一下舞台唤回再关闭。
    /// 舞台有常驻动画，XCTest 每次交互前的 idle 等待可能超过 4 秒，所以按「唤回 → 立刻按坐标点关闭 → 确认已收起」循环，最多 3 轮。
    private func closePlayer(_ app: XCUIApplication) {
        let close = app.buttons["player-close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "播放页应出现关闭按钮")
        var dismissed = false
        for _ in 0..<3 where !dismissed {
            // 以 v6 诊断状态文本为准（opacity 0 时 SwiftUI 的 accessibility frame 会变 inf，
            // 直接读 frame 判定不可靠）。c=0 → 点舞台唤回，等 c=1。
            if !waitForChrome(app, visible: true, timeout: 1) {
                print("DBG before tap: \(chromeState(app))")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                let shown = waitForChrome(app, visible: true, timeout: 3)
                print("DBG after tap: shown=\(shown) state=\(chromeState(app))")
                guard shown else { continue }
            }
            // 让 chrome 状态驱动的 updateUIView（窗口级 tap 识别器 isEnabled）先落定。
            // 这 0.4s 里 onAppear 排的 4 秒自动隐藏可能刚好到点（重新进入播放页时 chrome 初始可见）：
            // 再确认一次 c=1，掉了就点舞台唤回（hold 模式下唤回后不再自动隐藏）。
            Thread.sleep(forTimeInterval: 0.4)
            if !waitForChrome(app, visible: true, timeout: 0.3) {
                print("DBG chrome hidden before tap: \(chromeState(app))")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                guard waitForChrome(app, visible: true, timeout: 3) else { continue }
            }
            let f = close.frame
            let point: CGVector
            if f.midX.isFinite, f.midY.isFinite, f.width > 0, f.height > 0 {
                point = CGVector(dx: f.midX, dy: f.midY)
            } else {
                // 横屏 iPhone 16：safe-area 左 59 + padding 20 + 按钮中心 20；顶 20 + 20。
                point = CGVector(dx: 99.2, dy: 40.2)
            }
            print("DBG close tap: frame=\(f) point=\(point) hittable=\(close.isHittable) state=\(chromeState(app))")
            // 之前 app.coordinate(点 frame 中心).tap() 只触发了舞台的 2 个 tap 手势（n +2），按钮 action 没跑；
            // 改用元素自身的 activation point 点击（hittable=true 已确认）。
            close.tap()
            // 不能在这里再读 player-debug-state：关闭成功后播放页已销毁，exists 与 label 两次快照之间会消失，
            // 直接读 label 会抛「No matches found for ... player-debug-state」把测试判失败。
            print("DBG close tap done: exists=\(close.exists)")
            dismissed = waitUntilGone(close, timeout: 3)
        }
        XCTAssertTrue(dismissed, "播放页关闭按钮应可见可点击（点舞台唤回 chrome）")
    }

    func testWallTileTapExpandsTo6x6PlaysAndOpensPlayerViaEnter() {
        continueAfterFailure = false
        let app = launchApp()

        let songTile = app.buttons["wall-tile-song:local:seed-0"].firstMatch
        XCTAssertTrue(songTile.waitForExistence(timeout: 15), "首屏应渲染出种子歌曲磁贴")
        XCTAssertTrue(songTile.isHittable, "歌曲磁贴必须可命中")
        attachScreenshot("01-wall-initial")

        // 单击歌曲：就地展开为 6×6 聚焦卡，周围卡片让位。
        songTile.tap()
        let playButton = app.buttons["wall-focus-play"].firstMatch
        XCTAssertTrue(playButton.waitForExistence(timeout: 4), "单击歌曲后应就地展开聚焦卡并出现播放键")
        XCTAssertTrue(playButton.isHittable, "聚焦卡播放键必须可点击")

        // 聚焦卡必须完整落在屏幕内，上下给 chrome 与迷你播放条留出空间。
        let card = app.descendants(matching: .any).matching(identifier: "wall-focus-card").firstMatch
        if card.waitForExistence(timeout: 2) {
            let f = card.frame
            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThan(f.width, 250, "6×6 聚焦卡宽度应约 285pt（iPhone 16 横屏全屏布局），实际 \(f)")
            XCTAssertLessThanOrEqual(f.width, screen.width - 16, "聚焦卡不应顶到屏幕左右边")
            XCTAssertGreaterThanOrEqual(f.minY, 36, "聚焦卡顶部不应被 chrome 压住，实际 y=\(f.minY)")
            XCTAssertLessThanOrEqual(f.maxY, screen.height - 36, "聚焦卡底部不应被迷你播放条压住，实际 maxY=\(f.maxY)")
        }
        attachScreenshot("02-focus-expanded-6x6")

        // 聚焦卡「加入队列」：播放前队列为空，点后应切换成「已在队列」。
        let enqueue = app.buttons["wall-focus-enqueue"].firstMatch
        XCTAssertTrue(enqueue.waitForExistence(timeout: 3), "聚焦卡应有加入队列按钮")
        XCTAssertTrue(enqueue.isHittable)
        enqueue.tap()
        XCTAssertTrue(waitForLabel(enqueue, contains: "已在队列", timeout: 4), "加入队列后按钮应变成「已在队列」")
        attachScreenshot("03-focus-enqueued")

        // 点聚焦卡播放键：只开始播放，不自动打开播放页（上游语义），底部出现迷你播放条。
        playButton.tap()
        let miniBar = app.buttons["wall-mini-player"].firstMatch
        XCTAssertTrue(miniBar.waitForExistence(timeout: 8), "点播放键后应开始播放并出现底部迷你播放条")
        XCTAssertFalse(app.buttons["player-close"].firstMatch.exists, "聚焦卡播放键不应自动跳进播放页")
        XCTAssertTrue(waitForLabel(playButton, contains: "暂停", timeout: 8), "播放后聚焦卡播放键应显示「暂停」，实际：\(playButton.label)")
        XCTAssertTrue(miniBar.label.contains("雨爱"), "迷你播放条应显示当前曲《雨爱》，实际：\(miniBar.label)")
        attachScreenshot("04-focus-playing-mini-bar")

        // 正在播放的聚焦卡出现「进入播放页」键：点它进入全屏播放页。
        let enter = app.buttons["wall-focus-enter"].firstMatch
        XCTAssertTrue(enter.waitForExistence(timeout: 4), "正在播放时聚焦卡应出现进入播放页按钮")
        XCTAssertTrue(enter.isHittable)
        enter.tap()
        let close = app.buttons["player-close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "点进入按钮必须打开播放页")
        let playerTitle = app.staticTexts["player-title"].firstMatch
        if playerTitle.waitForExistence(timeout: 2) {
            XCTAssertTrue(playerTitle.label.contains("雨爱"), "播放页应显示《雨爱》，实际：\(playerTitle.label)")
        }
        attachScreenshot("05-player-opened-from-enter")

        // 关闭播放页：回到墙，聚焦卡仍在，迷你播放条仍在。
        closePlayer(app)
        XCTAssertTrue(miniBar.waitForExistence(timeout: 6), "返回墙后迷你播放条应仍在")
        attachScreenshot("06-wall-after-player-close")

        // 迷你播放条也可点：重新打开播放页。
        miniBar.tap()
        closePlayer(app)
        XCTAssertTrue(miniBar.waitForExistence(timeout: 6))

        // 关闭按钮收起聚焦卡：歌曲磁贴重新出现。
        let dismiss = app.buttons["wall-focus-close"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 3), "聚焦卡应有关闭按钮")
        dismiss.tap()
        XCTAssertTrue(songTile.waitForExistence(timeout: 4), "关闭聚焦卡后原歌曲磁贴应恢复显示")
        attachScreenshot("07-wall-focus-dismissed")
    }

    func testDoubleTapWallTileStartsPlaybackWithoutPlayer() {
        continueAfterFailure = false
        let app = launchApp()

        let songTile = app.buttons["wall-tile-song:local:seed-0"].firstMatch
        XCTAssertTrue(songTile.waitForExistence(timeout: 15))
        XCTAssertTrue(songTile.isHittable)
        songTile.doubleTap()

        let miniBar = app.buttons["wall-mini-player"].firstMatch
        XCTAssertTrue(miniBar.waitForExistence(timeout: 8), "双击歌曲磁贴应直接开始播放")
        XCTAssertTrue(miniBar.label.contains("雨爱"), "当前曲应为《雨爱》，实际：\(miniBar.label)")
        XCTAssertFalse(app.buttons["player-close"].firstMatch.exists, "双击歌曲不应自动跳进播放页")
        attachScreenshot("08-double-tap-plays")
    }

    func testWallTopChromeButtonsRespond() {
        continueAfterFailure = false
        let app = launchApp()

        let refresh = app.buttons["wall-tool-refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 15))
        let search = app.buttons["wall-tool-search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertTrue(search.isHittable)

        search.tap()
        // 搜索 tab 的输入框会出现；验证顶部搜索按钮可响应并切页。
        let searchField = app.textFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "顶部搜索按钮应能切到搜索页")
        attachScreenshot("09-search-tab-opened")
    }

    func testWallSettingsButtonOpensSettings() {
        continueAfterFailure = false
        let app = launchApp()

        let settings = app.buttons["wall-tool-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        let navTitle = app.navigationBars["设置"].firstMatch
        let textTitle = app.staticTexts["设置"].firstMatch
        let opened = navTitle.waitForExistence(timeout: 4) || textTitle.waitForExistence(timeout: 2)
        XCTAssertTrue(opened, "顶部设置按钮应打开设置页")
        attachScreenshot("10-settings-opened")
    }
}