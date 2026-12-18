import XCTest
@testable import Folia

// MARK: - 本地搜索索引单测：分词 + SQLite 倒排交集

final class SourcesAIndexTests: XCTestCase {

    private var dbURL: URL!

    override func setUpWithError() throws {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dbURL = dir.appendingPathComponent("SourcesAIndexTests-\(UUID().uuidString).sqlite")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dbURL)
    }

    func testTokenizeLatin() {
        let tokens = Set(LocalIndexStore.tokenize("Hello World"))
        XCTAssertEqual(tokens, ["hello", "world"])
    }

    func testTokenizeCjkCharsAndBigrams() {
        let tokens = Set(LocalIndexStore.tokenize("你好世界"))
        XCTAssertTrue(tokens.contains("你"))
        XCTAssertTrue(tokens.contains("好"))
        XCTAssertTrue(tokens.contains("世"))
        XCTAssertTrue(tokens.contains("界"))
        XCTAssertTrue(tokens.contains("你好"))
        XCTAssertTrue(tokens.contains("好世"))
        XCTAssertTrue(tokens.contains("世界"))
    }

    func testTokenizeSplitsPunctuation() {
        let tokens = Set(LocalIndexStore.tokenize("晴天, 周杰伦"))
        XCTAssertTrue(tokens.contains("晴天"))
        XCTAssertTrue(tokens.contains("周"))
        XCTAssertTrue(tokens.contains("杰伦"))
    }

    func testSearchIntersection() throws {
        let store = LocalIndexStore(dbPath: dbURL)
        try store.open()
        let now = Date()
        let tracks = [
            LocalTrack(id: "t1", relativePath: "a/晴天.mp3", title: "晴天",
                       artistNames: ["周杰伦"], albumName: "叶惠美",
                       durationMs: 260_000, fileSize: 10_000, modifiedAt: now, addedAt: now,
                       folder: "a"),
            LocalTrack(id: "t2", relativePath: "b/稻香.mp3", title: "稻香",
                       artistNames: ["周杰伦"], albumName: "魔杰座",
                       durationMs: 230_000, fileSize: 9_000, modifiedAt: now, addedAt: now,
                       folder: "b"),
            LocalTrack(id: "t3", relativePath: "c/普通歌曲.mp3", title: "普通歌曲",
                       artistNames: ["林歌手"], albumName: "专辑",
                       durationMs: 200_000, fileSize: 8_000, modifiedAt: now, addedAt: now,
                       folder: "c"),
        ]
        try store.replaceTracks(tracks)

        let byTitle = store.search(keyword: "晴天")
        XCTAssertEqual(byTitle.map(\.id), ["t1"])

        // 交集：标题「晴天」+ 艺人「周杰伦」应仍命中 t1；与另一首标题交集应为空。
        let combined = store.search(keyword: "晴天 周杰伦")
        XCTAssertEqual(combined.map(\.id), ["t1"])

        let byArtist = store.search(keyword: "周杰伦")
        XCTAssertEqual(Set(byArtist.map(\.id)), ["t1", "t2"])

        let miss = store.search(keyword: "不存在的词")
        XCTAssertEqual(miss.count, 0)
    }

    func testGrouping() throws {
        let store = LocalIndexStore(dbPath: dbURL)
        try store.open()
        let now = Date()
        let tracks = [
            LocalTrack(id: "t1", relativePath: "a/晴天.mp3", title: "晴天",
                       artistNames: ["周杰伦"], albumName: "叶惠美",
                       durationMs: 260_000, fileSize: 10_000, modifiedAt: now, addedAt: now, folder: "a"),
            LocalTrack(id: "t2", relativePath: "a/三年二班.mp3", title: "三年二班",
                       artistNames: ["周杰伦"], albumName: "叶惠美",
                       durationMs: 250_000, fileSize: 9_000, modifiedAt: now, addedAt: now, folder: "a"),
        ]
        try store.replaceTracks(tracks)

        let albums = store.albums()
        XCTAssertEqual(albums.first(where: { $0.name == "叶惠美" })?.count, 2)

        let artists = store.artists()
        XCTAssertEqual(artists.first(where: { $0.name == "周杰伦" })?.count, 2)

        let folders = store.folders()
        XCTAssertEqual(folders.first(where: { $0.name == "a" })?.count, 2)
    }
}
