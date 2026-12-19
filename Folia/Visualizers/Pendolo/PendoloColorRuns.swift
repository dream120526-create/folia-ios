import Foundation

// MARK: - 时计配色分段（对齐上游 pendoloColorRuns.ts）
// 相邻同色字形合并成一个排版安全的文本段。

public struct PendoloColorRun: Equatable, Sendable {
    public var key: String
    public var text: String
    public var color: String
}

/// 上游 buildPendoloColorRuns（colorRuns.ts:12-29）。
public func buildPendoloColorRuns(text: String, graphemeStart: Int,
                                  tokenColors: [String: String], fallbackColor: String) -> [PendoloColorRun] {
    var runs: [PendoloColorRun] = []
    Array(text).enumerated().forEach { localIndex, grapheme in
        let key = String(graphemeStart + localIndex)
        let color = tokenColors[key] ?? fallbackColor
        if let last = runs.last, last.color == color {
            runs[runs.count - 1].text += String(grapheme)
            return
        }
        runs.append(PendoloColorRun(key: "\(graphemeStart + localIndex)-\(color)",
                                    text: String(grapheme), color: color))
    }
    return runs
}

// MARK: - 逐字素着色索引表（对齐上游 wordColoring.ts 的 buildWordColorRanges + resolveTokenColorMap）

private struct PendoloWordColorRange {
    var start: Int
    var end: Int
    var color: String
    var priority: Int
}

private func pendoloIsCJK(_ text: String) -> Bool {
    text.unicodeScalars.contains { sc in
        let v = sc.value
        return (0x4E00...0x9FA5).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }
}

private func pendoloNormalizeToken(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for sc in text.lowercased().unicodeScalars {
        let v = sc.value
        if (v >= 0x30 && v <= 0x39) || (v >= 0x61 && v <= 0x7A) || v == 0x5F {
            out.append(sc)
        }
    }
    return String(out)
}

/// 为一行歌词生成「字素序号字符串 → 颜色」映射（键与 buildPendoloColorRuns 的 `String(graphemeStart + localIndex)` 一致）。
public func buildPendoloTokenColors(text: String, wordColors: [Theme.WordColor]?) -> [String: String] {
    guard let wordColors, !wordColors.isEmpty else { return [:] }
    let graphemes = Array(text)
    guard !graphemes.isEmpty else { return [:] }

    var ranges: [PendoloWordColorRange] = []
    var englishColors: [String: (color: String, priority: Int)] = [:]

    func appendPhraseRange(_ phraseText: String, color: String) {
        let phrase = Array(phraseText)
        guard !phrase.isEmpty else { return }
        let priority = phrase.count
        var cursor = 0
        while cursor + phrase.count <= graphemes.count {
            var found = -1
            for k in cursor...(graphemes.count - phrase.count) {
                if Array(graphemes[k..<(k + phrase.count)]) == phrase { found = k; break }
            }
            if found < 0 { break }
            ranges.append(PendoloWordColorRange(start: found, end: found + phrase.count,
                                                color: color, priority: priority))
            cursor = found + max(phrase.count, 1)
        }
    }

    func appendLatinToken(_ raw: String, color: String) {
        let word = pendoloNormalizeToken(raw)
        guard !word.isEmpty else { return }
        let priority = word.count
        if let existing = englishColors[word], existing.priority >= priority { return }
        englishColors[word] = (color, priority)
    }

    for entry in wordColors {
        let target = entry.word.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, !entry.color.isEmpty else { continue }
        if pendoloIsCJK(target) {
            // 混合语种：CJK 连续段按整串匹配；西文/数字段归一化后并入 token 词表（避免「爱love」整串匹配不到西文部分）。
            var phrase = ""
            var latin = ""
            for ch in target {
                let s = String(ch)
                if pendoloIsCJK(s) {
                    if !latin.isEmpty { appendLatinToken(latin, color: entry.color); latin = "" }
                    phrase.append(ch)
                } else if ch.isWhitespace || ch.isPunctuation || ch.isSymbol {
                    if !phrase.isEmpty { appendPhraseRange(phrase, color: entry.color); phrase = "" }
                    if !latin.isEmpty { appendLatinToken(latin, color: entry.color); latin = "" }
                } else {
                    if !phrase.isEmpty { appendPhraseRange(phrase, color: entry.color); phrase = "" }
                    latin.append(ch)
                }
            }
            if !phrase.isEmpty { appendPhraseRange(phrase, color: entry.color) }
            if !latin.isEmpty { appendLatinToken(latin, color: entry.color) }
        } else {
            for raw in target.components(separatedBy: .whitespaces) {
                appendLatinToken(raw, color: entry.color)
            }
        }
    }

    if !englishColors.isEmpty {
        let isWordChar: (Character) -> Bool = { ch in
            guard let v = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 else { return false }
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || v == 0x5F
        }
        var i = 0
        while i < graphemes.count {
            if isWordChar(graphemes[i]) {
                let start = i
                while i < graphemes.count, isWordChar(graphemes[i]) { i += 1 }
                let word = pendoloNormalizeToken(String(graphemes[start..<i]))
                if let hit = englishColors[word] {
                    ranges.append(PendoloWordColorRange(start: start, end: i,
                                                        color: hit.color, priority: hit.priority))
                }
            } else {
                i += 1
            }
        }
    }

    guard !ranges.isEmpty else { return [:] }
    let prioritySorted = ranges.sorted { a, b in
        if a.priority != b.priority { return a.priority > b.priority }
        if a.start != b.start { return a.start < b.start }
        return a.end < b.end
    }
    var selected: [PendoloWordColorRange] = []
    for range in prioritySorted {
        let overlaps = selected.contains { $0.start < range.end && range.start < $0.end }
        if !overlaps { selected.append(range) }
    }
    var colors: [String: String] = [:]
    for range in selected where range.start < range.end {
        for index in range.start..<min(range.end, graphemes.count) {
            colors[String(index)] = range.color
        }
    }
    return colors
}