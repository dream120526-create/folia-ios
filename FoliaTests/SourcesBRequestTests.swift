import XCTest
@testable import Folia

/// 请求构造 / id 映射单测：InnerTube context、Spotify 授权 URL、令牌对解析、各源歌曲归一化。
final class SourcesBRequestTests: XCTestCase {

    // MARK: YTM InnerTube context

    func testYTMContextClientFields() {
        let body = YTMClient.contextBody(clientVersion: "1.20260707.12.00")
        let context = body["context"] as? [String: Any]
        let client = context?["client"] as? [String: Any]
        XCTAssertEqual(client?["clientName"] as? String, "WEB_REMIX")
        XCTAssertEqual(client?["clientVersion"] as? String, "1.20260707.12.00")
        XCTAssertEqual(client?["hl"] as? String, "zh-CN")
        XCTAssertEqual(client?["timeZone"] as? String, "UTC")
        XCTAssertEqual(client?["utcOffsetMinutes"] as? Int, 0)
    }

    func testYTMSongIdMapping() {
        let renderer: [String: Any] = [
            "playlistItemData": ["videoId": "dQw4w9WgXcQ"],
            "flexColumns": [
                ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Song"]]]]],
                ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [
                    ["text": "Artist", "navigationEndpoint": ["browseEndpoint": ["browseId": "UCxxx"]]]
                ]]]],
                ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Album"]]]]],
            ],
        ]
        let song = YTMParse.song(fromListItem: renderer)
        XCTAssertEqual(song?.id, "dQw4w9WgXcQ")
        XCTAssertEqual(song?.source, "ytm")
        XCTAssertEqual(song?.data?["videoId"]?.stringValue, "dQw4w9WgXcQ")
        XCTAssertEqual(song?.lyricIds?["ytm"], "dQw4w9WgXcQ")
    }

    func testYTMFormatsExtraction() {
        let player: [String: Any] = [
            "streamingData": ["adaptiveFormats": [
                ["formatId": "139", "url": "https://audio.example/139", "mimeType": "audio/mp4", "bitrate": 48000],
                ["formatId": "251", "url": "https://audio.example/251", "mimeType": "audio/webm", "bitrate": 128000],
            ]],
        ]
        let formats = YTMParse.formats(from: player)
        XCTAssertEqual(formats.count, 2)
        guard let first = formats.first else { return XCTFail("格式列表为空") }
        XCTAssertEqual(first.itag, 139)
        XCTAssertTrue(first.audioOnly)
        XCTAssertEqual(YTMParse.parseDuration("3:45"), 225_000)
    }

    // MARK: Spotify 授权 URL

    func testSpotifyAuthorizeURLConstruction() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        guard let url = SpotifyClient().authorizeURL(state: "state-1", verifier: verifier) else {
            return XCTFail("授权 URL 构造失败")
        }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["client_id"], SpotifyConstants.clientId)
        XCTAssertEqual(items["redirect_uri"], SpotifyConstants.redirectURI)
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["code_challenge"], SpotifyPKCE.challenge(verifier: verifier))
        XCTAssertEqual(items["state"], "state-1")
    }

    func testSpotifySongNormalize() {
        let raw: [String: Any] = [
            "uri": "spotify:track:7yG3kD9vQ8mP2nL5rW4tAb",
            "name": "Song",
            "artists": ["items": [["uri": "spotify:artist:ar1", "profile": ["name": "Artist"]]]],
            "albumOfTrack": ["uri": "spotify:album:al1", "name": "Album",
                              "coverArt": ["sources": [["url": "https://i.scdn.co/x", "width": 300]]]],
            "duration": ["totalMilliseconds": 185_000],
        ]
        let song = SpotifyNormalize.songOf(raw)
        XCTAssertEqual(song?.id, "7yG3kD9vQ8mP2nL5rW4tAb")
        XCTAssertEqual(song?.source, "spotify")
        XCTAssertEqual(song?.album?.name, "Album")
        XCTAssertEqual(song?.album?.coverUrl, "https://i.scdn.co/x")
        XCTAssertEqual(song?.durationMs, 185_000)
        XCTAssertEqual(song?.artists.first?.name, "Artist")
        XCTAssertEqual(song?.data?["spotifyId"]?.stringValue, "7yG3kD9vQ8mP2nL5rW4tAb")
    }

    func testSpotifyPlaylistNormalize() {
        let row: [String: Any] = [
            "uri": "spotify:playlist:pl12345678901234567890",
            "name": "List",
            "images": [["sources": [["url": "https://i.scdn.co/p"]]]],
            "ownerV2": ["data": ["name": "Owner"]],
            "content": ["totalCount": 12],
        ]
        let playlist = SpotifyNormalize.playlistOf(row)
        XCTAssertEqual(playlist?.id, "pl12345678901234567890")
        XCTAssertEqual(playlist?.name, "List")
        XCTAssertEqual(playlist?.creator, "Owner")
        XCTAssertEqual(playlist?.coverUrl, "https://i.scdn.co/p")
        XCTAssertEqual(playlist?.trackCount, 12)
    }

    func testSpotifyLyricTimestamp() {
        XCTAssertEqual(SpotifyNormalize.lrcTimestamp(0), "00:00.00")
        XCTAssertEqual(SpotifyNormalize.lrcTimestamp(61_500), "01:01.50")
        XCTAssertEqual(SpotifyNormalize.lrcTimestamp(3_661_234), "61:01.23")
    }

    // MARK: 网易云 / 波点归一化

    func testNeteaseSongIdMapping() {
        let raw: [String: Any] = [
            "id": 33_897_262, "name": "晴天",
            "artists": [["id": "123", "name": "周杰伦"]],
            "album": ["id": "456", "name": "叶惠美", "picUrl": "https://p1.music.126.net/x.jpg"],
            "dt": 269_000, "fee": 0,
        ]
        let song = NeteaseSource.song(fromRaw: raw)
        XCTAssertEqual(song?.id, "33897262")
        XCTAssertEqual(song?.source, "netease")
        XCTAssertEqual(song?.lyricIds?["netease"], "33897262")
        XCTAssertEqual(song?.artists.first?.name, "周杰伦")
        XCTAssertEqual(song?.durationMs, 269_000)
    }

    func testBodianSongIdMapping() {
        let raw: [String: Any] = [
            "id": 123_456, "songName": "歌名", "name": "原名",
            "artists": [["id": "a1", "name": "歌手"]],
            "albumId": "al1", "album": "专辑", "albumPic": "https://xxx.kuwo.cn/y.jpg",
            "duration": 240, "freeSign": "fs123",
        ]
        let song = BodianSource.song(fromRaw: raw)
        XCTAssertEqual(song?.id, "123456")
        XCTAssertEqual(song?.source, "bodian")
        XCTAssertEqual(song?.data?["freeSign"]?.stringValue, "fs123")
        XCTAssertEqual(song?.durationMs, 240_000)
    }

    // MARK: Apple Music 令牌对与 id 前缀

    @MainActor
    func testAppleMusicTokenPairParsing() {
        let pair = AppleMusicSource.parseTokenPair("developerToken=aaa.bbb.ccc;musicUserToken=yyy")
        XCTAssertEqual(pair["developerToken"], "aaa.bbb.ccc")
        XCTAssertEqual(pair["musicUserToken"], "yyy")

        let json = AppleMusicSource.parseTokenPair(#"{"developerToken":"x","musicUserToken":"y"}"#)
        XCTAssertEqual(json["developerToken"], "x")
        XCTAssertEqual(json["musicUserToken"], "y")
    }

    func testAppleMusicCatalogIdMapping() {
        let raw: [String: Any] = [
            "id": "123456", "type": "songs",
            "attributes": [
                "name": "歌", "artistName": "艺人", "albumName": "专辑",
                "durationInMillis": 200_000,
                "artwork": ["url": "https://example.com/{w}x{h}.jpg"],
                "playParams": ["id": "pl1", "catalogId": "234567"],
            ],
            "relationships": [
                "artists": ["data": [["id": "ar1", "attributes": ["name": "艺人"]]]],
                "albums": ["data": [["id": "al1", "attributes": ["name": "专辑"]]]],
            ],
        ]
        let song = AppleMusicAPI.song(fromItem: raw)
        XCTAssertEqual(song?.id, "234567")
        XCTAssertEqual(song?.source, "appleMusic")
        XCTAssertEqual(song?.coverUrl, "https://example.com/512x512.jpg")
        XCTAssertEqual(song?.durationMs, 200_000)
    }

    func testAppleMusicLibraryIdPrefixKept() {
        let raw: [String: Any] = [
            "id": "i.abc123xyz", "type": "library-songs",
            "attributes": [
                "name": "上传曲", "artistName": "我", "durationInMillis": 180_000,
                "playParams": ["id": "i.abc123xyz", "isLibrary": true],
            ],
        ]
        let song = AppleMusicAPI.song(fromItem: raw)
        XCTAssertEqual(song?.id, "i.abc123xyz")
        XCTAssertEqual(song?.source, "appleMusic")
    }
}
