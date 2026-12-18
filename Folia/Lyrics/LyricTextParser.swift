import Foundation

// MARK: - 歌词文本解析器（固定契约）
// `public struct LyricTextParser { public init(); public func parse(_ raw: String) -> LyricData? }`
// 自动识别：普通 LRC / 增强 LRC（<mm:ss.xx> 逐字）/ 解密后 KRC 文本（<offset,duration,0>）/
// QRC/YRC 括号字标签 / TTML（agent / 背景人声 / songPart）。语义对齐上游 src/utils/lyrics/parserCore.ts。

public struct LyricTextParser {
    public init() {}

    /// 自动识别格式并解析；无可解析行返回 nil。
    public func parse(_ raw: String) -> LyricData? {
        let normalized = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        let format = detectFormat(normalized)
        let data: LyricData?
        switch format {
        case .ttml:
            data = TtmlLyricParser.parse(normalized)
        case .vtt:
            data = parseVTT(normalized)
        case .krc:
            data = parseKRC(normalized)
        case .qrc:
            data = parseQRC(normalized)
        case .yrc:
            data = parseYRC(normalized)
        case .enhancedLrc:
            data = parseEnhancedLRC(normalized)
        case .awlrc:
            data = parseAwlrc(normalized)
        case .lrc:
            data = parseLRC(normalized)
        }
        guard let result = data, !result.lines.isEmpty else { return nil }
        return result
    }

    // MARK: 格式识别（对齐 formatDetection.ts）

    enum LyricFormat { case lrc, enhancedLrc, vtt, ttml, qrc, yrc, krc, awlrc }

    private func detectFormat(_ content: String) -> LyricFormat {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let ttmlRoot = trimmed.range(of: "<tt", options: [.regularExpression, .caseInsensitive]) != nil
        if ttmlRoot && (trimmed.contains("http://www.w3.org/ns/ttml")
            || trimmed.contains("itunes:timing=") || trimmed.contains("ttm:agent=") || trimmed.contains("ttm:role=")) {
            return .ttml
        }
        let vttTiming = "(?:^|\\n)\\s*(?:\\d{2}:)?\\d{2}:\\d{2}\\.\\d{3}\\s*-->\\s*(?:\\d{2}:)?\\d{2}:\\d{2}\\.\\d{3}"
        if trimmed.hasPrefix("WEBVTT") || matches(vttTiming, in: trimmed) { return .vtt }

        // 逐字容器格式：行头 [ms,ms] + 字标签
        let lineHead = "^\\" + "[(\\d+),(\\d+)\\" + "]"
        let hasLineHead = matches(lineHead, in: trimmed)
        if hasLineHead {
            if trimmed.contains("<") && !trimmed.contains("(") { return .krc }
            if trimmed.contains("(") && !trimmed.contains("<") { return .qrc }
            // 同时存在尖括号与圆括号标签时按上游：KRC 用尖括号，QRC/YRC 用圆括号
            if trimmed.contains("(") { return .yrc }
            return .krc
        }

        // AWLRC（酷狗/LX 容器）：行头 [hh:mm:ss.ms]，分数为逐字毫秒；字标签 <offsetMs,durationMs>。
        let awlrcHead = "^\\[(\\d{1,3}(?::\\d{1,3}){0,2})\\.(\\d{1,3})\\]"
        if matches(awlrcHead, in: trimmed) {
            let hasWordTag = matches("<\\d+,\\d+(?:,\\d+)?>", in: trimmed)
            let hasThreePartHead = matches("^\\[\\d{1,3}:\\d{2,3}:\\d{2,3}\\.\\d{1,3}\\]", in: trimmed)
            if hasWordTag || hasThreePartHead { return .awlrc }
        }

        let angleRegex = "<\\d{2,3}:\\d{2}[.:]\\d{2,3}>"
        let inlineBracket = "(?:^|\\n)\\s*\\[\\d{2}:\\d{2}[.:]\\d{2,3}\\][^\\[\\]\\n]+(?:\\[\\d{2}:\\d{2}[.:]\\d{2,3}\\][^\\[\\]\\n]*)+"
        if matches(angleRegex, in: trimmed) || matches(inlineBracket, in: trimmed) { return .enhancedLrc }
        return .lrc
    }

    // MARK: 正则工具

    private func matches(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    // MARK: 普通 LRC（行同步，对齐 parseLRC）

    private func parseLRC(_ content: String) -> LyricData {
        let metadata = extractLrcMetadata(content)
        var rawEntries: [TimedTextEntry] = []
        var isSorted = true
        var lastStartTime = -Double.infinity

        let lines = content.components(separatedBy: .newlines)
        for rawLine in lines {
            guard let entry = parseSimpleTimedEntry(rawLine) else { continue }
            if entry.startTime < lastStartTime { isSorted = false }
            lastStartTime = entry.startTime
            rawEntries.append(entry)
        }
        if !isSorted {
            rawEntries.sort { $0.startTime < $1.startTime }
        }

        var out: [LyricLine] = []
        for (index, current) in rawEntries.enumerated() {
            let next = rawEntries[safe: index + 1]
            let endTime = estimateLrcLineEndTime(text: current.text, startTime: current.startTime, nextStartTime: next?.startTime)
            out.append(LyricLine(words: buildTimedWords(text: current.text, startTime: current.startTime, endTime: endTime),
                                 startTime: current.startTime, endTime: endTime, fullText: current.text))
        }
        var data = LyricData(lines: finalizeParsedLines(out), isWordByWord: false)
        data.title = metadata.title
        data.artist = metadata.artist
        return data
    }

    /// LRC 元数据：[ti:标题] / [ar:歌手] / [al:专辑]，对齐上游 parserCore 元数据行处理。
    private func extractLrcMetadata(_ content: String) -> (title: String?, artist: String?) {
        let pattern = #"^\[(ti|ar|al|by|offset)\s*:\s*(.*)\]$"#
        let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        var title: String?; var artist: String?
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let m = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            let key = String(line[Range(m.range(at: 1), in: line)!]).lowercased()
            let value = String(line[Range(m.range(at: 2), in: line)!]).trimmingCharacters(in: .whitespaces)
            if value.isEmpty { continue }
            switch key {
            case "ti": title = title ?? value
            case "ar": artist = artist ?? value
            default: break
            }
        }
        return (title, artist)
    }

    /// 解析 `[mm:ss.xx]文本` 简单行；无时间戳返回 nil（对齐 parseSimpleTimedTextEntry）
    private func parseSimpleTimedEntry(_ rawLine: String) -> TimedTextEntry? {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard let head = regex("^\\[(\\d{2,3}):(\\d{2})[.:](\\d{2,3})\\]") else { return nil }
        let headRange = NSRange(line.startIndex..., in: line)
        guard let m = head.firstMatch(in: line, range: headRange) else { return nil }
        guard let headRangeMatched = Range(m.range(at: 0), in: line) else { return nil }
        let text = String(line[headRangeMatched.upperBound...])
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let minute = String(line[Range(m.range(at: 1), in: line)!])
        let second = String(line[Range(m.range(at: 2), in: line)!])
        let fraction = String(line[Range(m.range(at: 3), in: line)!])
        return TimedTextEntry(startTime: parseLrcTimestamp(minute, second, fraction), text: text)
    }

    // MARK: 增强 LRC（对齐 parseEnhancedLRC）

    private func parseEnhancedLRC(_ content: String) -> LyricData {
        var drafts: [DraftLine] = []
        var isSorted = true
        var lastStartTime = -Double.infinity
        var title: String?
        var artist: String?

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let meta = parseMetadata(line) {
                if meta.key == "ti" { title = meta.value } else { artist = meta.value }
                continue
            }
            let body: String
            if let head = regex("^\\[(\\d{2,3}):(\\d{2})[.:](\\d{2,3})\\]")?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                body = String(line[Range(head.range(at: 0), in: line)!.upperBound...])
            } else {
                body = line
            }

            let angleDraft = buildPreciseDraft(body, pattern: "<(\\d{2,3}):(\\d{2})[.:](\\d{2,3})>")
            if let draft = angleDraft {
                if draft.startTime < lastStartTime { isSorted = false }
                lastStartTime = draft.startTime
                drafts.append(draft); continue
            }
            let bracketDraft = buildPreciseDraft(line, pattern: "\\[(\\d{2,3}):(\\d{2})[.:](\\d{2,3})\\]")
            if let draft = bracketDraft {
                if draft.startTime < lastStartTime { isSorted = false }
                lastStartTime = draft.startTime
                drafts.append(draft); continue
            }
            if let entry = parseSimpleTimedEntry(line) {
                if entry.startTime < lastStartTime { isSorted = false }
                lastStartTime = entry.startTime
                drafts.append(DraftLine(words: [], startTime: entry.startTime, endTime: nil, fullText: entry.text))
            }
        }
        if !isSorted { drafts.sort { $0.startTime < $1.startTime } }

        var out: [LyricLine] = []
        for (index, draft) in drafts.enumerated() {
            var lineEnd = max(draft.endTime ?? drafts[safe: index + 1]?.startTime ?? (draft.startTime + 5),
                              draft.startTime + 0.001)
            let words: [LyricWord]
            if !draft.words.isEmpty {
                words = draft.words.enumerated().map { wi, w in
                    let nextStart = draft.words[safe: wi + 1]?.startTime
                    let fallbackEnd = nextStart ?? lineEnd
                    let end = max(w.endTime ?? fallbackEnd, w.startTime + 0.001)
                    return LyricWord(text: w.text, startTime: w.startTime, endTime: end)
                }
            } else {
                words = buildTimedWords(text: draft.fullText, startTime: draft.startTime, endTime: lineEnd)
            }
            if let last = words.last { lineEnd = max(lineEnd, last.endTime) }
            out.append(LyricLine(words: words, startTime: draft.startTime, endTime: lineEnd, fullText: draft.fullText))
        }
        var data = LyricData(lines: finalizeParsedLines(out),
                             isWordByWord: drafts.contains { !$0.words.isEmpty })
        data.title = title; data.artist = artist
        return data
    }

    /// 按时间戳标记切出逐字 draft（对齐 buildPreciseLineDraft）
    private func buildPreciseDraft(_ content: String, pattern: String) -> DraftLine? {
        guard let regex = regex(pattern) else { return nil }
        let fullRange = NSRange(content.startIndex..., in: content)
        let matches = regex.matches(in: content, range: fullRange)
        guard matches.count >= 2 else { return nil }

        var words: [DraftWord] = []
        var fullText = ""
        for index in 0..<matches.count - 1 {
            let current = matches[index]
            let next = matches[index + 1]
            let segment = content[Range(current.range(at: 0), in: content)!.upperBound..<Range(next.range(at: 0), in: content)!.lowerBound]
                .replacingOccurrences(of: "\r", with: "")
            fullText += segment
            guard !segment.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let start = parseLrcTimestamp(
                String(content[Range(current.range(at: 1), in: content)!]),
                String(content[Range(current.range(at: 2), in: content)!]),
                String(content[Range(current.range(at: 3), in: content)!]))
            let end = parseLrcTimestamp(
                String(content[Range(next.range(at: 1), in: content)!]),
                String(content[Range(next.range(at: 2), in: content)!]),
                String(content[Range(next.range(at: 3), in: content)!]))
            words.append(DraftWord(text: segment, startTime: start, endTime: end))
        }
        let trailingStart = matches.last!.range(at: 0)
        let trailing = content[Range(trailingStart, in: content)!.upperBound...]
            .replacingOccurrences(of: "\r", with: "")
        fullText += trailing
        if trailing.trimmingCharacters(in: .whitespaces).isEmpty == false {
            let start = parseLrcTimestamp(
                String(content[Range(matches.last!.range(at: 1), in: content)!]),
                String(content[Range(matches.last!.range(at: 2), in: content)!]),
                String(content[Range(matches.last!.range(at: 3), in: content)!]))
            words.append(DraftWord(text: trailing, startTime: start, endTime: nil))
        }
        guard !fullText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return DraftLine(words: words, startTime: words.first?.startTime ?? 0,
                         endTime: words.last?.endTime, fullText: fullText)
    }

    // MARK: KRC（酷狗，字标签相对行首；对齐 parseKRC）

    private func parseKRC(_ content: String) -> LyricData {
        var embeddedTranslations: [String] = []
        var embeddedRomanizations: [String] = []
        if let langMatch = regex("\\[language:([^\\]]*)\\]")?.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
           let decoded = decodeKrcLanguageTag(String(content[Range(langMatch.range(at: 1), in: content)!])) {
            embeddedRomanizations = decoded.romanization
            embeddedTranslations = decoded.translation
        }

        var raw: [DraftLine] = []
        var isSorted = true
        var lastStartTime = -Double.infinity
        let headRegex = regex("^\\[(\\d+),(\\d+)\\](.*)")
        let wordRegex = regex("<(\\d+),(\\d+)(?:,\\d+)?>([^<]*)")

        for rawLine in content.components(separatedBy: .newlines) {
            guard let head = headRegex?.firstMatch(in: rawLine, range: NSRange(rawLine.startIndex..., in: rawLine)),
                  let lineStartMs = Double(String(rawLine[Range(head.range(at: 1), in: rawLine)!])),
                  let lineDurMs = Double(String(rawLine[Range(head.range(at: 2), in: rawLine)!])) else { continue }
            let rest = String(rawLine[Range(head.range(at: 3), in: rawLine)!])
            let lineStart = lineStartMs / 1000
            let lineEnd = (lineStartMs + lineDurMs) / 1000

            var words: [LyricWord] = []
            var fullText = ""
            if let wordRegex {
                for wm in wordRegex.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)) {
                    let offsetMs = Double(String(rest[Range(wm.range(at: 1), in: rest)!])) ?? 0
                    let durMs = Double(String(rest[Range(wm.range(at: 2), in: rest)!])) ?? 0
                    let text = String(rest[Range(wm.range(at: 3), in: rest)!])
                    let wordStartMs = lineStartMs + offsetMs
                    words.append(LyricWord(text: text, startTime: wordStartMs / 1000,
                                           endTime: (wordStartMs + durMs) / 1000))
                    fullText += text
                }
            }
            if words.isEmpty {
                let trimmed = rest.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty, !trimmed.hasPrefix("[") && !trimmed.hasPrefix("<") {
                    words = buildTimedWords(text: trimmed, startTime: lineStart, endTime: lineEnd)
                    fullText = trimmed
                }
            }
            guard !words.isEmpty else { continue }
            if lineStart < lastStartTime { isSorted = false }
            lastStartTime = lineStart
            raw.append(DraftLine(words: words.map { DraftWord(text: $0.text, startTime: $0.startTime, endTime: $0.endTime) },
                                 startTime: lineStart, endTime: lineEnd, fullText: fullText))
        }
        if !isSorted { raw.sort { $0.startTime < $1.startTime } }

        let out: [LyricLine] = raw.enumerated().map { index, line in
            var lyric = LyricLine(words: line.words.map { LyricWord(text: $0.text, startTime: $0.startTime, endTime: $0.endTime ?? line.endTime ?? line.startTime) },
                                  startTime: line.startTime, endTime: line.endTime ?? line.startTime, fullText: line.fullText)
            lyric.translation = embeddedTranslations[safe: index]
            lyric.romanization = embeddedRomanizations[safe: index]
            return lyric
        }
        return LyricData(lines: finalizeParsedLines(out), isWordByWord: true)
    }

    // MARK: AWLRC（酷狗/LX 容器，字标签相对行首；对齐 parserCore.parseAwlrc）

    private func parseAwlrc(_ content: String) -> LyricData {
        var drafts: [DraftLine] = []
        var title: String?
        var artist: String?
        let headRegex = regex("^\\[(\\d{1,3}(?::\\d{1,3}){0,2})\\.(\\d{1,3})\\](.*)")
        let wordRegex = regex("<(\\d+),(\\d+)(?:,\\d+)?>([^<]*)")

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let meta = parseMetadata(line) {
                if meta.key == "ti" { title = meta.value } else { artist = meta.value }
                continue
            }
            guard let head = headRegex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            let fields = String(line[Range(head.range(at: 1), in: line)!])
            let fraction = String(line[Range(head.range(at: 2), in: line)!])
            let rest = String(line[Range(head.range(at: 3), in: line)!])
            let startTime = parseAwlrcTimestamp(fields, fraction)

            var words: [DraftWord] = []
            var fullText = ""
            var cursorMs = 0
            if let wordRegex {
                for wm in wordRegex.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)) {
                    let offsetMs = max(Int(String(rest[Range(wm.range(at: 1), in: rest)!])) ?? 0, cursorMs)
                    let durationMs = max(Int(String(rest[Range(wm.range(at: 2), in: rest)!])) ?? 0, 1)
                    let text = String(rest[Range(wm.range(at: 3), in: rest)!])
                    words.append(DraftWord(text: text,
                                          startTime: startTime + Double(offsetMs) / 1000,
                                          endTime: startTime + Double(offsetMs + durationMs) / 1000))
                    cursorMs = offsetMs + durationMs
                    fullText += text
                }
            }
            if words.isEmpty || fullText.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            drafts.append(DraftLine(words: words, startTime: startTime,
                                    endTime: startTime + Double(cursorMs) / 1000, fullText: fullText))
        }
        drafts.sort { $0.startTime < $1.startTime }

        var out: [LyricLine] = []
        for (index, draft) in drafts.enumerated() {
            let next = drafts[safe: index + 1]
            let derivedEnd = draft.endTime ?? draft.startTime
            let endTime = next.map { min(derivedEnd, $0.startTime) } ?? derivedEnd
            let words = draft.words.map { word in
                LyricWord(text: word.text, startTime: word.startTime,
                          endTime: max(word.endTime ?? endTime, word.startTime + 0.001))
            }
            out.append(LyricLine(words: words, startTime: draft.startTime,
                                  endTime: max(endTime, draft.startTime + 0.001), fullText: draft.fullText))
        }
        var data = LyricData(lines: finalizeParsedLines(out), isWordByWord: true)
        data.title = title
        data.artist = artist
        return data
    }

    // MARK: QRC（QQ，圆括号绝对毫秒标签；对齐 parseQRC）

    private func parseQRC(_ content: String) -> LyricData {
        parseBracketWordTrack(content, tagRegex: "\\((\\d+),(\\d+)(?:,\\d+)?\\)", absolute: true, format: .qrc)
    }

    // MARK: YRC（对齐 parseYRC）

    private func parseYRC(_ content: String) -> LyricData {
        parseBracketWordTrack(content, tagRegex: "\\((\\d+),(\\d+),(\\d+)\\)", absolute: true, format: .yrc)
    }

    private func parseBracketWordTrack(_ content: String, tagRegex: String, absolute: Bool, format: LyricFormat) -> LyricData {
        var raw: [DraftLine] = []
        var isSorted = true
        var lastStartTime = -Double.infinity
        let headRegex = regex("^\\[(\\d+),(\\d+)\\](.*)")
        let tagRegex = regex(tagRegex)

        for rawLine in content.components(separatedBy: .newlines) {
            guard let head = headRegex?.firstMatch(in: rawLine, range: NSRange(rawLine.startIndex..., in: rawLine)),
                  let lineStartMs = Double(String(rawLine[Range(head.range(at: 1), in: rawLine)!])),
                  let lineDurMs = Double(String(rawLine[Range(head.range(at: 2), in: rawLine)!])) else { continue }
            let rest = String(rawLine[Range(head.range(at: 3), in: rawLine)!])
            let lineStart = lineStartMs / 1000
            let lineEnd = (lineStartMs + lineDurMs) / 1000

            let tagMatches = tagRegex?.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)) ?? []
            guard !tagMatches.isEmpty else { continue }

            // 按标签切出前后文本块（对齐 parseQRC 的 textChunks 归属规则）
            var chunks: [String] = []
            var cursor = 0
            for tag in tagMatches {
                chunks.append(String(rest[rest.index(rest.startIndex, offsetBy: cursor)..<Range(tag.range(at: 0), in: rest)!.lowerBound]))
                cursor = rest.distance(from: rest.startIndex, to: Range(tag.range(at: 0), in: rest)!.upperBound)
            }
            chunks.append(String(rest[rest.index(rest.startIndex, offsetBy: cursor)...]))

            let prefersLeading = chunks[0].trimmingCharacters(in: .whitespaces).count > 0
                && chunks.last!.trimmingCharacters(in: .whitespaces).isEmpty
            let prefersTrailing = chunks[0].trimmingCharacters(in: .whitespaces).isEmpty
                && chunks.last!.trimmingCharacters(in: .whitespaces).count > 0

            var words: [LyricWord] = []
            var fullText = ""
            for (index, tag) in tagMatches.enumerated() {
                let leading = chunks[safe: index] ?? ""
                let trailing = chunks[safe: index + 1] ?? ""
                var text: String
                if prefersLeading { text = leading }
                else if prefersTrailing { text = trailing }
                else if trailing.trimmingCharacters(in: .whitespaces).count > 0 && leading.trimmingCharacters(in: .whitespaces).isEmpty { text = trailing }
                else if leading.trimmingCharacters(in: .whitespaces).count > 0 && trailing.trimmingCharacters(in: .whitespaces).isEmpty { text = leading }
                else { text = trailing.count >= leading.count ? trailing : leading }
                guard !text.isEmpty else { continue }
                let startMs = Double(String(rest[Range(tag.range(at: 1), in: rest)!])) ?? 0
                let durMs = Double(String(rest[Range(tag.range(at: 2), in: rest)!])) ?? 0
                words.append(LyricWord(text: text, startTime: startMs / 1000,
                                       endTime: (startMs + durMs) / 1000))
                fullText += text
            }
            guard !words.isEmpty else { continue }
            if lineStart < lastStartTime { isSorted = false }
            lastStartTime = lineStart
            raw.append(DraftLine(words: words.map { DraftWord(text: $0.text, startTime: $0.startTime, endTime: $0.endTime) },
                                 startTime: lineStart, endTime: lineEnd, fullText: fullText))
        }
        if !isSorted { raw.sort { $0.startTime < $1.startTime } }

        let out: [LyricLine] = raw.map { line in
            LyricLine(words: line.words.map { LyricWord(text: $0.text, startTime: $0.startTime, endTime: $0.endTime ?? line.endTime ?? line.startTime) },
                      startTime: line.startTime, endTime: line.endTime ?? line.startTime, fullText: line.fullText)
        }
        return LyricData(lines: finalizeParsedLines(out), isWordByWord: true)
    }

    // MARK: VTT（对齐 parseVTT）

    private func parseVTT(_ content: String) -> LyricData {
        let entries = parseVttEntries(content)
        var out: [LyricLine] = []
        for (index, current) in entries.enumerated() {
            let next = entries[safe: index + 1]
            let fallbackEnd = next?.startTime ?? current.startTime + 5
            let endTime = max(current.endTime ?? fallbackEnd, current.startTime + 0.1)
            out.append(LyricLine(words: buildTimedWords(text: current.text, startTime: current.startTime, endTime: endTime),
                                 startTime: current.startTime, endTime: endTime, fullText: current.text))
        }
        return LyricData(lines: finalizeParsedLines(out), isWordByWord: false)
    }

    private func parseVttEntries(_ vttString: String) -> [TimedTextEntry] {
        let normalized = vttString.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        let blocks = normalized.components(separatedBy: "\n\n")
        var entries: [TimedTextEntry] = []
        let timingRegex = regex("^((?:\\d{2}:)?\\d{2}:\\d{2}\\.\\d{3})\\s*-->\\s*((?:\\d{2}:)?\\d{2}:\\d{2}\\.\\d{3})(?:\\s+.*)?$")

        for block in blocks {
            let lines = block.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let first = lines.first, first != "WEBVTT", !first.hasPrefix("NOTE"),
                  first != "STYLE", first != "REGION" else { continue }
            guard let timingIndex = lines.firstIndex(where: { timingRegex?.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }),
                  let m = timingRegex?.firstMatch(in: lines[timingIndex], range: NSRange(lines[timingIndex].startIndex..., in: lines[timingIndex])) else { continue }
            let cueLines = Array(lines[(timingIndex + 1)...])
            let text = stripVttCueText(cueLines.joined(separator: " "))
            guard !text.isEmpty else { continue }
            entries.append(TimedTextEntry(startTime: parseVttTimestamp(String(lines[timingIndex][Range(m.range(at: 1), in: lines[timingIndex])!])),
                                          endTime: parseVttTimestamp(String(lines[timingIndex][Range(m.range(at: 2), in: lines[timingIndex])!])),
                                          text: text))
        }
        entries.sort { $0.startTime < $1.startTime }
        return entries
    }

    private func stripVttCueText(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&nbsp;", with: " ")
        t = t.replacingOccurrences(of: "&amp;", with: "&")
        t = t.replacingOccurrences(of: "&lt;", with: "<")
        t = t.replacingOccurrences(of: "&gt;", with: ">")
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: 元数据与 KRC 语言标签

    private func parseMetadata(_ line: String) -> (key: String, value: String)? {
        guard let m = regex("^\\[(ti|ar):([^\\]]*)\\]$", options: .caseInsensitive)?
            .firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        let key = String(line[Range(m.range(at: 1), in: line)!]).lowercased()
        let value = String(line[Range(m.range(at: 2), in: line)!]).trimmingCharacters(in: .whitespaces)
        return (key, value)
    }

    private func decodeKrcLanguageTag(_ encoded: String) -> (translation: [String], romanization: [String])? {
        var clean = encoded.trimmingCharacters(in: .whitespaces)
        while clean.count % 4 != 0 { clean += "=" }
        guard let data = Data(base64Encoded: clean),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { return nil }
        var translation: [String] = []
        var romanization: [String] = []
        for item in content {
            guard let type = item["type"] as? Int, let lyric = item["lyricContent"] as? [Any] else { continue }
            let lines = lyric.map { entry -> String in
                String(describing: entry).trimmingCharacters(in: .whitespaces)
            }
            if type == 0 { romanization = lines } else if type == 1 { translation = lines }
        }
        return (translation, romanization)
    }
}

// MARK: Draft 中间结构

private struct DraftWord {
    var text: String
    var startTime: Double
    var endTime: Double?
}

private struct DraftLine {
    var words: [DraftWord]
    var startTime: Double
    var endTime: Double?
    var fullText: String
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
