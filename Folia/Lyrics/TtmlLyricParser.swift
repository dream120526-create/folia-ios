import Foundation

// MARK: - TTML 解析（对齐上游 ttmlConversion.ts + @applemusic-like-lyrics/ttml 行为子集）
// 不引第三方库：用 Foundation XMLParser（SAX）抽取 <p> 行、<span> 逐字、翻译/音译、
// agentId / songPart / blockIndex / 背景人声（不同 agent 重叠行折叠为 backgroundVocals）。

enum TtmlLyricParser {

    static func parse(_ source: String) -> LyricData? {
        let delegate = TtmlDelegate()
        let parser = XMLParser(data: Data(source.utf8))
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()

        let lines = delegate.finalizeLines()
        guard !lines.isEmpty else { return nil }
        return LyricData(lines: lines, isWordByWord: delegate.timingMode == .word)
    }
}

private final class TtmlDelegate: NSObject, XMLParserDelegate {
    enum TimingMode { case line, word }

    struct SyllableDraft {
        var text: String = ""
        var start: Double = 0
        var end: Double = 0
        var role: String?
        var ruby: [LyricRuby]?
    }

    struct LineDraft {
        var begin: Double = 0
        var end: Double = 0
        var text: String = ""
        var syllables: [SyllableDraft] = []
        var translation: [LyricAlternateText] = []
        var romanization: [LyricAlternateText] = []
        var agentId: String?
        var songPart: String?
        var blockIndex: Int?
        var id: String?
    }

    var timingMode: TimingMode = .line
    private var lineStack: [LineDraft] = []
    private var currentSyllable: SyllableDraft?
    private var currentText: String?
    private var currentRole: String?
    private var allLines: [LineDraft] = []

    // MARK: 工具

    private func localName(_ raw: String) -> String {
        raw.components(separatedBy: ":").last ?? raw
    }

    private func attr(_ attrs: [String: String], _ name: String) -> String? {
        for (key, value) in attrs where localName(key) == name { return value }
        return nil
    }

    private func parseTime(_ value: String?) -> Double {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return 0 }
        let parts = value.components(separatedBy: ":")
        var hours = 0.0, minutes = 0.0, seconds = 0.0
        if parts.count == 3 {
            hours = Double(parts[0]) ?? 0; minutes = Double(parts[1]) ?? 0; seconds = Double(parts[2]) ?? 0
        } else if parts.count == 2 {
            minutes = Double(parts[0]) ?? 0; seconds = Double(parts[1]) ?? 0
        } else {
            seconds = Double(parts[0]) ?? 0
        }
        return hours * 3600 + minutes * 60 + seconds
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        let name = localName(elementName)
        if name == "meta" {
            if let kind = attr(attributeDict, "name"), kind.lowercased().contains("timing"),
               let mode = attr(attributeDict, "content")?.lowercased() {
                timingMode = mode == "word" ? .word : .line
            }
            return
        }
        if name == "p" {
            var draft = LineDraft()
            draft.begin = parseTime(attr(attributeDict, "begin") ?? attr(attributeDict, "start"))
            draft.end = parseTime(attr(attributeDict, "end") ?? attr(attributeDict, "dur"))
            draft.agentId = attr(attributeDict, "agentId") ?? attr(attributeDict, "agent")
            draft.songPart = attr(attributeDict, "songPart") ?? attr(attributeDict, "role")
            draft.id = attr(attributeDict, "key")
            if let block = attr(attributeDict, "blockIndex") ?? attr(attributeDict, "block"), let i = Int(block) {
                draft.blockIndex = i
            }
            lineStack.append(draft)
            return
        }
        if name == "span", var line = lineStack.last {
            var syl = SyllableDraft()
            syl.start = parseTime(attr(attributeDict, "begin") ?? attr(attributeDict, "start"))
            syl.end = parseTime(attr(attributeDict, "end") ?? attr(attributeDict, "dur"))
            syl.role = attr(attributeDict, "role")
            currentSyllable = syl
            currentRole = syl.role
            currentText = ""
            lineStack[lineStack.count - 1] = line
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentText != nil { currentText?.append(string) }
        let isAlternate = currentRole == "translation" || currentRole == "romanization"
        if var line = lineStack.last, !isAlternate {
            line.text.append(string)
            lineStack[lineStack.count - 1] = line
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(elementName)
        if name == "span", var line = lineStack.last, var syl = currentSyllable {
            syl.text = (currentText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if syl.text.isEmpty == false {
                let role = syl.role ?? ""
                let alternate = LyricAlternateText(role: role.isEmpty ? "translation" : role,
                                                  text: syl.text)
                if role == "romanization" {
                    line.romanization.append(alternate)
                } else if role == "translation" {
                    line.translation.append(alternate)
                } else {
                    line.syllables.append(syl)
                }
            }
            lineStack[lineStack.count - 1] = line
            currentSyllable = nil
            currentText = nil
            currentRole = nil
            return
        }
        if name == "p", let draft = lineStack.popLast() {
            allLines.append(draft)
        }
    }

    // MARK: 组装（对齐 convertLine / buildWordsFromSyllables / foldAgentOverlapHarmonyLines）

    func finalizeLines() -> [LyricLine] {
        var converted: [LyricLine] = []
        for draft in allLines {
            let words = Self.buildWords(from: draft.syllables, fallbackText: draft.text,
                                       startTime: draft.begin, endTime: draft.end)
            guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !words.isEmpty else { continue }
            var line = LyricLine(words: words, startTime: draft.begin, endTime: draft.end,
                                 fullText: draft.text.trimmingCharacters(in: .whitespacesAndNewlines))
            line.translation = draft.translation.first?.text
            line.romanization = draft.romanization.first?.text
            line.alternateTexts = draft.translation + draft.romanization
            line.agentId = draft.agentId
            line.songPart = draft.songPart
            line.blockIndex = draft.blockIndex
            line.id = draft.id
            if draft.songPart?.lowercased() == "chorus" {
                line.isChorus = true
                line.chorusOrigin = "source"
            }
            converted.append(line)
        }

        // 不同 agent 重叠行折叠为主线的背景人声（对齐 foldAgentOverlapHarmonyLines）
        var mainLines: [LyricLine] = []
        for line in converted {
            let match = mainLines.reversed().first { main in
                guard let a = main.agentId, let b = line.agentId, a != b else { return false }
                return line.endTime < main.endTime && line.startTime > main.startTime
                    && (main.blockIndex == nil || line.blockIndex == nil || main.blockIndex == line.blockIndex)
            }
            guard var main = match else { mainLines.append(line); continue }
            let vocal = LyricBackgroundVocal(text: line.fullText, startTime: line.startTime, endTime: line.endTime,
                                            words: line.words, agentId: line.agentId,
                                            translation: line.translation, romanization: line.romanization)
            var existing = main.backgroundVocals ?? (main.backgroundVocal.map { [$0] } ?? [])
            existing.append(vocal)
            main.backgroundVocals = existing
            main.backgroundVocal = existing.first
            if let idx = mainLines.firstIndex(of: main) { mainLines[idx] = main }
        }
        return finalizeParsedLines(mainLines)
    }

    private static func buildWords(from syllables: [SyllableDraft], fallbackText: String,
                                  startTime: Double, endTime: Double) -> [LyricWord] {
        let fallback = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        if syllables.isEmpty {
            return fallback.isEmpty ? [] : buildTimedWords(text: fallback, startTime: startTime, endTime: endTime)
        }
        // 单行单字（itunes:timing="Line"）：退化为行同步均匀分词（对齐上游单音节兜底）
        if syllables.count == 1,
           syllables[0].text.trimmingCharacters(in: .whitespaces) == fallback {
            let estimated = buildTimedWords(text: fallback, startTime: startTime, endTime: endTime)
            if estimated.count > 1 { return estimated }
        }

        let westernJoinable: (String) -> Bool = { text in
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !isCJKText(trimmed) else { return false }
            return trimmed.range(of: "[\\p{Script=Latin}\\p{N}'’`-]", options: .regularExpression) != nil
        }

        let converted = syllables.map { syl -> LyricSyllable in
            LyricSyllable(text: syl.text, startTime: syl.start, endTime: syl.end)
        }
        var words: [LyricWord] = []
        var group: [LyricSyllable] = []
        func flush() {
            guard !group.isEmpty else { return }
            let text = group.map { $0.text }.joined()
            if !text.isEmpty {
                words.append(LyricWord(text: text, startTime: group.first!.startTime,
                                       endTime: group.last!.endTime, syllables: group))
            }
            group = []
        }
        for index in converted.indices {
            let current = converted[index]
            let next = converted[safe: index + 1]
            group.append(current)
            let shouldMerge = next.map {
                !current.text.hasSuffix(" ") && westernJoinable(current.text) && westernJoinable($0.text)
            } ?? false
            if !shouldMerge { flush() }
        }
        flush()
        return words
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
