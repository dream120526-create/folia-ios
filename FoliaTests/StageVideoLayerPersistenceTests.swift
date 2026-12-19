import XCTest
@testable import Folia

final class StageVideoLayerPersistenceTests: XCTestCase {
    func testVideoLayerConfigCodableRoundTrip() throws {
        let config = VideoLayerConfig(
            enabled: true, videoPath: "layers/intro.mp4",
            frame: VideoLayerFrame(centerX: 0.25, centerY: -0.1, scale: 1.3, rotation: 0.4),
            opacity: 0.85, muted: true)
        let data = try JSONEncoder().encode(config)
        let back = try JSONDecoder().decode(VideoLayerConfig.self, from: data)
        XCTAssertEqual(back, config)
        XCTAssertEqual(back.frame.centerX, 0.25, accuracy: 1e-6)
        XCTAssertEqual(back.frame.rotation, 0.4, accuracy: 1e-6)
    }

    func testPerSongConfigDictionaryRoundTrip() throws {
        let perSong: [String: VideoLayerConfig] = [
            "kugou:ABC": VideoLayerConfig(enabled: true, videoPath: "a.mp4",
                                          frame: .identity, opacity: 1, muted: true),
            "qq:DEF": VideoLayerConfig(enabled: false, videoPath: nil,
                                       frame: VideoLayerFrame(centerX: 0.1, centerY: 0.2, scale: 1, rotation: 0),
                                       opacity: 0.6, muted: true),
        ]
        let data = try JSONEncoder().encode(perSong)
        let back = try JSONDecoder().decode([String: VideoLayerConfig].self, from: data)
        XCTAssertEqual(back, perSong)
        guard let backEntry = back["qq:DEF"] else {
            XCTFail("缺少 qq:DEF 配置")
            return
        }
        XCTAssertEqual(backEntry.opacity, 0.6, accuracy: 1e-6)
    }

    func testGlobalConfigDefaultIsDisabled() {
        let global = VideoLayerConfig()
        XCTAssertFalse(global.enabled)
        XCTAssertNil(global.videoPath)
        XCTAssertEqual(global.frame, .identity)
    }
}
