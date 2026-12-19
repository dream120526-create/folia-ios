import XCTest
import WebKit
@testable import Folia

// MARK: - Apple Music companion 注入脚本回归测试
//
// 根因（v5）：WKWebView.callAsyncJavaScript 把 arguments 的键注入成「顶层具名变量」，
// 并不会生成可用的 `arguments.path` 属性。旧脚本全写 `arguments.xxx`，运行时得到 undefined，
// 在 `arguments.path.startsWith(...)` 处直接抛 JS TypeError → WKError → Home 映射为「服务暂时不可用」。
// 这里既做静态防回归，也在真实 WKWebView 里执行脚本验证具名变量路径。

@MainActor
final class AppleMusicCompanionScriptTests: XCTestCase {

    private func makeWebView() -> WKWebView {
        WKWebView(frame: CGRect(x: 0, y: 0, width: 120, height: 80))
    }

    func testScriptsDoNotReferenceArgumentsObject() {
        let scripts = [
            "play": AppleMusicCompanionDriver.playJavaScript,
            "seek": AppleMusicCompanionDriver.seekJavaScript,
            "volume": AppleMusicCompanionDriver.setVolumeJavaScript,
            "webRequest": AppleMusicCompanionDriver.webRequestJavaScript,
        ]
        for (name, script) in scripts {
            XCTAssertFalse(script.contains("arguments."), "\(name) 脚本仍错误访问 arguments 对象")
        }
        XCTAssertTrue(AppleMusicCompanionDriver.webRequestJavaScript.contains("const tryPaths = [path]"))
        XCTAssertTrue(AppleMusicCompanionDriver.webRequestJavaScript.contains("options || {}"))
        XCTAssertTrue(AppleMusicCompanionDriver.playJavaScript.contains("catalogId"))
        XCTAssertTrue(AppleMusicCompanionDriver.playJavaScript.contains("startSec"))
    }

    func testWebRequestExecutesWithNamedArgumentsInRealWebView() async throws {
        let web = makeWebView()
        let setup = """
        window.__calls = [];
        window.MusicKit = {
          getInstance: () => ({
            api: { v3: { music: async (p, q) => {
              window.__calls.push({ path: p, options: q });
              return { status: 200, data: { data: [{ id: 'us', attributes: { name: 'Storefront' } }] } };
            } } }
          })
        };
        return true;
        """
        _ = try await web.callAsyncJavaScript(setup, arguments: [:], in: nil, contentWorld: .page)
        let result = try await web.callAsyncJavaScript(
            AppleMusicCompanionDriver.webRequestJavaScript,
            arguments: ["path": "v1/me/storefront", "options": ["limit": "5"], "method": "GET", "bodyText": ""],
            in: nil, contentWorld: .page
        )
        let dict = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(dict["ok"] as? Bool, true)
        XCTAssertEqual((dict["status"] as? NSNumber)?.intValue, 200)
        let data = try XCTUnwrap(dict["data"] as? [String: Any])
        let items = try XCTUnwrap(data["data"] as? [[String: Any]])
        XCTAssertEqual(items.first?["id"] as? String, "us")

        let calls = try await web.callAsyncJavaScript("return window.__calls;", arguments: [:], in: nil, contentWorld: .page)
        let list = try XCTUnwrap(calls as? [[String: Any]])
        XCTAssertEqual(list.first?["path"] as? String, "v1/me/storefront")
        let options = try XCTUnwrap(list.first?["options"] as? [String: Any])
        XCTAssertEqual(options["limit"] as? String, "5")
    }

    func testPlaySeekAndVolumeScriptsBindNamedArguments() async throws {
        let web = makeWebView()
        let setup = """
        window.__queue = null;
        window.__played = 0;
        window.__seeked = -1;
        const mkStub = {
          setQueue: async (opts) => { window.__queue = opts; },
          play: async () => { window.__played += 1; },
          seekToTime: async (seconds) => { window.__seeked = seconds; },
          volume: 0.5
        };
        window.MusicKit = { getInstance: () => mkStub };
        return true;
        """
        _ = try await web.callAsyncJavaScript(setup, arguments: [:], in: nil, contentWorld: .page)

        let playResult = try await web.callAsyncJavaScript(
            AppleMusicCompanionDriver.playJavaScript,
            arguments: ["catalogId": "1440833098", "startSec": 12.5],
            in: nil, contentWorld: .page
        )
        XCTAssertEqual((playResult as? [String: Any])?["ok"] as? Bool, true)

        let queueRaw = try await web.callAsyncJavaScript("return window.__queue;", arguments: [:], in: nil, contentWorld: .page)
        let queue = try XCTUnwrap(queueRaw as? [String: Any])
        XCTAssertEqual(queue["song"] as? String, "1440833098")
        XCTAssertEqual((queue["startTime"] as? NSNumber)?.doubleValue, 12.5)
        let playedRaw = try await web.callAsyncJavaScript("return window.__played;", arguments: [:], in: nil, contentWorld: .page)
        let played = try XCTUnwrap(playedRaw as? NSNumber)
        XCTAssertEqual(played.intValue, 1)

        _ = try await web.callAsyncJavaScript(
            AppleMusicCompanionDriver.seekJavaScript,
            arguments: ["seconds": 33.0], in: nil, contentWorld: .page)
        let seekedRaw = try await web.callAsyncJavaScript("return window.__seeked;", arguments: [:], in: nil, contentWorld: .page)
        let seeked = try XCTUnwrap(seekedRaw as? NSNumber)
        XCTAssertEqual(seeked.doubleValue, 33.0, accuracy: 0.001)

        _ = try await web.callAsyncJavaScript(
            AppleMusicCompanionDriver.setVolumeJavaScript,
            arguments: ["volume": 0.25], in: nil, contentWorld: .page)
        let volumeRaw = try await web.callAsyncJavaScript(
            "return window.MusicKit.getInstance().volume;", arguments: [:], in: nil, contentWorld: .page)
        let volumeValue = try XCTUnwrap(volumeRaw as? NSNumber)
        XCTAssertEqual(volumeValue.doubleValue, 0.25, accuracy: 0.001)
    }
}