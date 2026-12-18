import Foundation

/// YouTube Music InnerTube 原始 JSON 解析：响应嵌套层级随版本漂移，这里递归遍历渲染器，
/// 按渲染器类型提取歌曲 / 专辑 / 歌单卡片，避免写死某一条嵌套路径。
enum YTMParse {

    // MARK: 递归遍历

    static func walk(_ value: Any, visit: (_ renderer: [String: Any], _ key: String) -> Void) {
        if let dict = value as? [String: Any] {
            for (key, child) in dict {
                visit(dict, key)
                walk(child, visit: visit)
            }
        } else if let array = value as? [Any] {
            for child in array { walk(child, visit: visit) }
        }
    }

    // MARK: 歌曲行（musicResponsiveListItemRenderer）

    static func song(fromListItem renderer: [String: Any]) -> Song? {
        let playlistItemData = YTMJSON.object(renderer["playlistItemData"])
        let videoId = YTMJSON.string(playlistItemData["videoId"])
        guard !videoId.isEmpty else { return nil }

        let flexColumns = YTMJSON.array(renderer["flexColumns"])
        func flex(_ index: Int) -> (text: String, browseId: String) {
            guard flexColumns.count > index else { return ("", "") }
            let col = YTMJSON.object(flexColumns[index])
            let fr = YTMJSON.object(col["musicResponsiveListItemFlexColumnRenderer"])
            let textObj = YTMJSON.object(fr["text"])
            let runs = YTMJSON.array(textObj["runs"])
            guard let run = runs.first else { return ("", "") }
            let runDict = YTMJSON.object(run)
            let browseEndpoint = YTMJSON.object(YTMJSON.object(runDict["navigationEndpoint"])["browseEndpoint"])
            return (YTMJSON.string(runDict["text"]), YTMJSON.string(browseEndpoint["browseId"]))
        }
        let (title, _) = flex(0)
        let (artistText, artistId) = flex(1)
        let (albumText, albumId) = flex(2)
        guard !title.isEmpty else { return nil }

        let artists = artists(from: artistText, id: artistId)
        let thumb = YTMJSON.object(YTMJSON.object(renderer["thumbnail"])["musicThumbnailRenderer"])
        let thumbs = YTMJSON.array(YTMJSON.object(thumb["thumbnail"])["thumbnails"])
        let cover = thumbnailUrl(thumbs)

        var durationMs: Int?
        let fixed = YTMJSON.array(renderer["fixedColumns"])
        if let first = fixed.first {
            let fr = YTMJSON.object(first)
            let textObj = YTMJSON.object(YTMJSON.object(fr["musicResponsiveListItemFixedColumnRenderer"])["text"])
            let runs = YTMJSON.array(textObj["runs"])
            if let run = runs.first { durationMs = parseDuration(YTMJSON.string(YTMJSON.object(run)["text"])) }
        }

        let data: [String: JSONValue] = ["videoId": .string(videoId)]
        var song = Song(source: "ytm", id: videoId, title: title, artists: artists,
                        album: AlbumRef(id: albumId, name: albumText, coverUrl: cover),
                        durationMs: durationMs, coverUrl: cover,
                        lyricIds: ["ytm": videoId], data: data)
        song.publicId = videoId
        return song
    }

    private static func artists(from text: String, id: String) -> [ArtistRef] {
        let names = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return [] }
        return names.enumerated().map { idx, name in
            ArtistRef(id: idx == 0 ? id : "", name: name)
        }
    }

    static func collectSongs(in json: [String: Any]) -> [Song] {
        var songs: [Song] = []
        walk(json) { renderer, key in
            if key == "musicResponsiveListItemRenderer", let song = song(fromListItem: renderer) {
                songs.append(song)
            }
        }
        // 去重（同一视频可能出现在多个架位）
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }

    // MARK: 专辑 / 歌单卡片（musicTwoRowItemRenderer）

    static func collectionCards(in json: [String: Any]) -> [PlaylistSummary] {
        var cards: [PlaylistSummary] = []
        walk(json) { renderer, key in
            guard key == "musicTwoRowItemRenderer" else { return }
            let titleObj = YTMJSON.object(renderer["title"])
            let runs = YTMJSON.array(titleObj["runs"])
            guard let run = runs.first else { return }
            let runDict = YTMJSON.object(run)
            let name = YTMJSON.string(runDict["text"])
            let browseEndpoint = YTMJSON.object(YTMJSON.object(runDict["navigationEndpoint"])["browseEndpoint"])
            let browseId = YTMJSON.string(browseEndpoint["browseId"])
            guard !name.isEmpty, !browseId.isEmpty else { return }
            let thumb = YTMJSON.object(YTMJSON.object(renderer["thumbnail"])["musicThumbnailRenderer"])
            let thumbs = YTMJSON.array(YTMJSON.object(thumb["thumbnail"])["thumbnails"])
            let subtitle = YTMJSON.string(renderer["subtitle"])
            cards.append(PlaylistSummary(source: "ytm", id: browseId, name: name,
                                         coverUrl: thumbnailUrl(thumbs),
                                         creator: subtitle.isEmpty ? nil : subtitle))
        }
        var seen = Set<String>()
        return cards.filter { seen.insert($0.id).inserted }
    }

    // MARK: 封面

    private static func thumbnailUrl(_ thumbs: [Any]) -> String? {
        let entries = thumbs.compactMap { item -> (url: String, width: Int)? in
            let d = YTMJSON.object(item)
            let url = YTMJSON.string(d["url"])
            let width = YTMJSON.int(d["width"]) ?? 0
            guard !url.isEmpty else { return nil }
            return (url, width)
        }
        guard let best = entries.sorted(by: { $0.width < $1.width }).last else { return nil }
        var url = best.url
        if best.width < 544 {
            url = url.replacingOccurrences(of: "=w\\d+-h\\d+(-[^=/]*)?$", with: "=w544-h544", options: .regularExpression)
        }
        return url
    }

    // MARK: 时长

    static func parseDuration(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let minutes = parts[parts.count - 2]
        let seconds = parts[parts.count - 1]
        return (minutes * 60 + seconds) * 1000
    }

    // MARK: 歌词

    /// 从 /next 响应里取歌词页 browseId；无歌词返回 nil。
    static func lyricsBrowseId(from nextJson: [String: Any]) -> String? {
        var found: String?
        walk(nextJson) { renderer, key in
            guard key == "tabRenderer", found == nil else { return }
            let endpoint = YTMJSON.object(renderer["endpoint"])
            let browseEndpoint = YTMJSON.object(endpoint["browseEndpoint"])
            let config = YTMJSON.object(YTMJSON.object(browseEndpoint["browseEndpointContextSupportedConfigs"])["browseEndpointContextMusicConfig"])
            let pageType = YTMJSON.string(config["pageType"])
            if pageType == "MUSIC_PAGE_TYPE_TRACK_LYRICS" {
                found = YTMJSON.string(browseEndpoint["browseId"])
            }
        }
        return found
    }

    /// 把歌词页定时数据转成 LRC 原文（LyricTextParser 识别增强 LRC）；无定时数据返回纯文本。
    static func lrcFromLyricsPage(_ page: [String: Any]) -> String? {
        var timed: [Any]?
        walk(page) { renderer, key in
            if key == "timedLyricsModel", timed == nil {
                let data = YTMJSON.object(renderer["lyricsData"])
                timed = YTMJSON.array(data["timedLyricsData"])
            }
        }
        guard let entries = timed, !entries.isEmpty else {
            // 纯文本歌词
            var plain: String?
            walk(page) { renderer, key in
                if key == "description" || key == "content", plain == nil {
                    plain = YTMJSON.string(renderer[key])
                }
            }
            return plain
        }
        var lines: [String] = []
        for entry in entries {
            let e = YTMJSON.object(entry)
            let line = YTMJSON.string(e["lyricLine"])
            let cue = YTMJSON.object(e["cueRange"])
            let startMs = YTMJSON.int(cue["startTimeMilliseconds"]) ?? 0
            guard !line.isEmpty else { continue }
            let minute = startMs / 60000
            let second = (startMs % 60000) / 1000
            let millis = startMs % 1000
            lines.append(String(format: "[%02d:%02d.%03d]%@", minute, second, millis, line))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: 播放流格式

    struct YTMFormat {
        let itag: Int
        let url: String
        let mimeType: String
        let bitrate: Int
        let audioOnly: Bool
    }

    static func formats(from playerJson: [String: Any]) -> [YTMFormat] {
        let streaming = YTMJSON.object(playerJson["streamingData"])
        let raw = YTMJSON.array(streaming["adaptiveFormats"])
        return raw.compactMap { item in
            let d = YTMJSON.object(item)
            let url = YTMJSON.string(d["url"])
            guard !url.isEmpty else { return nil }
            let mimeType = YTMJSON.string(d["mimeType"])
            let itag = YTMJSON.int(d["formatId"]) ?? 0
            let bitrate = YTMJSON.int(d["bitrate"]) ?? 0
            return YTMFormat(itag: itag, url: url, mimeType: mimeType, bitrate: bitrate,
                             audioOnly: mimeType.hasPrefix("audio/"))
        }
    }
}
