import Foundation
import CoreGraphics

// MARK: - 歌词解析公共内核（对齐上游 src/utils/lyrics/parserCore.ts / estimatedLineTiming.ts / renderHints.ts）
// 时间单位：内部统一秒；KRC/QRC/YRC 行头与字标签内为毫秒，解析时除以 1000。

// MARK: 时序分级（对齐 renderHints.ts）

public enum LyricTimingClass: String {
    case normal, short, micro
}

public enum LyricTransitionMode: String {
    case normal, fast, none
}

public enum LyricWordRevealMode: String {
    case normal, fast, instant
}

/// 一行歌词的渲染提示（对应上游 LineRenderHints + LineTransitionTiming）。
public struct LineRenderHints: Equatable, Sendable {
    public var rawDuration: Double
    public var timingClass: LyricTimingClass
    public var renderEndTime: Double
    public var lineTransitionMode: LyricTransitionMode
    public var wordRevealMode: LyricWordRevealMode
    public var enterDuration: Double
    public var exitDuration: Double
    public var linePassHold: Double

    public init(rawDuration: Double, timingClass: LyricTimingClass, renderEndTime: Double,
                lineTransitionMode: LyricTransitionMode, wordRevealMode: LyricWordRevealMode,
                enterDuration: Double, exitDuration: Double, linePassHold: Double) {
        self.rawDuration = rawDuration
        self.timingClass = timingClass
        self.renderEndTime = renderEndTime
        self.lineTransitionMode = lineTransitionMode
        self.wordRevealMode = wordRevealMode
        self.enterDuration = enterDuration
        self.exitDuration = exitDuration
        self.linePassHold = linePassHold
    }
}

private enum RenderHintsConst {
    static let microLineDurationThreshold = 0.10
    static let shortLineDurationThreshold = 0.18
    static let microLineRenderFloor = 0.067
}

private func lastWordEndTime(_ line: LyricLine) -> Double {
    line.words.last?.endTime ?? line.endTime
}

private func transitionTiming(rawDuration: Double, mode: LyricTransitionMode, reveal: LyricWordRevealMode)
    -> (enterDuration: Double, exitDuration: Double, linePassHold: Double) {
    if mode == .none { return (0, 0, 0) }
    if mode == .fast {
        return (enterDuration: clamp(rawDuration * 0.45, 0.045, 0.06),
                exitDuration: clamp(rawDuration * 0.22, 0.03, 0.04),
                linePassHold: reveal == .instant ? 0 : 0.03)
    }
    let enter = min(0.42, max(0.22, max(rawDuration, 0.12) * 0.34))
    let exit = min(0.32, max(0.18, max(rawDuration, 0.12) * 0.18))
    return (enter, exit, reveal == .instant ? 0 : 0.06)
}

/// 由一行歌词推导渲染提示（对齐 buildLineRenderHints）
public func buildLineRenderHints(_ line: LyricLine) -> LineRenderHints {
    let rawDuration = max(line.endTime - line.startTime, 0)
    let timingClass: LyricTimingClass = rawDuration < RenderHintsConst.microLineDurationThreshold ? .micro
        : rawDuration < RenderHintsConst.shortLineDurationThreshold ? .short : .normal
    let transitionMode: LyricTransitionMode = timingClass == .micro ? .none : timingClass == .short ? .fast : .normal
    let reveal: LyricWordRevealMode = timingClass == .micro ? .instant : timingClass == .short ? .fast : .normal
    let timing = transitionTiming(rawDuration: rawDuration, mode: transitionMode, reveal: reveal)

    let lastWordEnd = max(lastWordEndTime(line), line.startTime)
    let linePassStart = lastWordEnd + timing.linePassHold
    let exitStart: Double
    if transitionMode == .fast {
        exitStart = max(line.startTime + timing.enterDuration + 0.01, linePassStart, line.endTime - timing.exitDuration)
    } else {
        exitStart = max(linePassStart, line.endTime - timing.exitDuration)
    }
    let renderEndTime: Double
    if transitionMode == .none {
        renderEndTime = max(line.endTime, line.startTime + RenderHintsConst.microLineRenderFloor)
    } else {
        renderEndTime = max(line.endTime, exitStart + timing.exitDuration)
    }
    return LineRenderHints(rawDuration: rawDuration, timingClass: timingClass, renderEndTime: renderEndTime,
                           lineTransitionMode: transitionMode, wordRevealMode: reveal,
                           enterDuration: timing.enterDuration, exitDuration: timing.exitDuration,
                           linePassHold: timing.linePassHold)
}

/// 行渲染结束时刻（对齐 getLineRenderEndTime）
public func lineRenderEndTime(_ line: LyricLine?) -> Double {
    guard let line else { return -.infinity }
    return buildLineRenderHints(line).renderEndTime
}

// MARK: 定时词拆分（对齐 estimatedLineTiming.buildTimedWords）

public func buildTimedWords(text: String, startTime: Double, endTime: Double) -> [LyricWord] {
    let duration = max(endTime - startTime, 0.1)
    let rawTokens = text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
    struct Token { let text: String; let weight: Double }
    var tokens: [Token] = []
    var totalWeight = 0.0

    for token in rawTokens {
        if isCJKText(token) {
            for char in splitLyricGraphemes(token) {
                let isPunct = char.range(of: "[，。！？、：；\"'）]", options: .regularExpression) != nil
                let weight = isPunct ? 0.0 : 1.0
                tokens.append(Token(text: char, weight: weight))
                totalWeight += weight
            }
        } else {
            let weight = 1 + Double(token.count) * 0.15
            tokens.append(Token(text: token, weight: weight))
            totalWeight += weight
        }
    }
    if totalWeight == 0 { totalWeight = 1 }

    let activeDuration = duration * 0.9
    let timePerWeight = activeDuration / totalWeight
    var currentWordStart = startTime
    var words: [LyricWord] = []

    for token in tokens {
        let wordDuration = token.weight * timePerWeight
        let finalDuration = max(wordDuration, 0.05)
        words.append(LyricWord(text: token.text, startTime: currentWordStart,
                               endTime: currentWordStart + finalDuration))
        if token.weight > 0 {
            currentWordStart += wordDuration
        } else {
            currentWordStart += 0.05
        }
    }

    if let last = words.last, last.endTime > endTime {
        let scale = (endTime - startTime) / (last.endTime - startTime)
        words = words.map { w in
            LyricWord(text: w.text,
                      startTime: startTime + (w.startTime - startTime) * scale,
                      endTime: startTime + (w.endTime - startTime) * scale)
        }
    }
    return words
}

/// 行同步 LRC 行尾估计（对齐 estimateLrcLineEndTime）
public func estimateLrcLineEndTime(text: String, startTime: Double, nextStartTime: Double?) -> Double {
    var duration = nextStartTime != nil ? nextStartTime! - startTime : 5
    let estimatedReadingTime = Double(text.count) * 0.5
    if duration > estimatedReadingTime + 2 && duration > 5 {
        duration = min(duration, estimatedReadingTime + 2)
    }
    return startTime + duration
}

// MARK: 间奏占位（对齐 parserCore.attachInterludes / INTERLUDE_FULL_TEXT）

public let lyricInterludeFullText = "......"

public func isInterludeLine(_ line: LyricLine) -> Bool {
    line.fullText == lyricInterludeFullText
}

private func makeInterlude(start: Double, end: Double) -> LyricLine {
    let duration = end - start
    let wordDuration = duration / 6
    var words: [LyricWord] = []
    for index in 0..<6 {
        words.append(LyricWord(text: ".",
                               startTime: start + Double(index) * wordDuration,
                               endTime: start + Double(index + 1) * wordDuration))
    }
    return LyricLine(words: words, startTime: start, endTime: end, fullText: lyricInterludeFullText)
}

public func attachInterludes(_ lines: [LyricLine]) -> [LyricLine] {
    var out: [LyricLine] = []
    guard let first = lines.first else { return [] }
    if first.startTime > 3 {
        out.append(makeInterlude(start: 0.5, end: first.startTime - 0.5))
    }
    for (index, current) in lines.enumerated() {
        out.append(current)
        if let next = lines[safe: index + 1] {
            let gap = next.startTime - current.endTime
            if gap > 3 {
                out.append(makeInterlude(start: current.endTime + 0.05, end: next.startTime - 0.05))
            }
        }
    }
    return out
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: 时间戳解析（对齐 parserCore.parseTimestamp / parseAwlrcTimestamp）

/// LRC `<mm:ss.xx>` / `[mm:ss.xx]`：分数为百分/千分秒
func parseLrcTimestamp(_ minute: String, _ second: String, _ fraction: String) -> Double {
    let min = Double(minute) ?? 0
    let sec = Double(second) ?? 0
    let frac = Double("0.\(fraction)") ?? 0
    return min * 60 + sec + frac
}

/// awlrc `[hh:mm:ss.ms]`：分数是逐字毫秒（非十进制小数）
func parseAwlrcTimestamp(_ fields: String, _ fraction: String) -> Double {
    var parts = fields.components(separatedBy: ":").compactMap { Double($0) }
    while parts.count < 3 { parts.insert(0, at: 0) }
    let hours = parts[0], minutes = parts[1], seconds = parts[2]
    let ms = (Double(fraction) ?? 0) / 1000
    return hours * 3600 + minutes * 60 + seconds + ms
}

func parseVttTimestamp(_ value: String) -> Double {
    let parts = value.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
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

// MARK: 交替轨（翻译/音译）±1s 贪心配对（对齐 findTranslationsForSortedStartTimes）

struct TimedTextEntry {
    var startTime: Double
    var endTime: Double?
    var text: String
}

private let alternateMatchWindow = 1.0

private func lowerBoundByStartTime(_ entries: [TimedTextEntry], _ time: Double) -> Int {
    var low = 0, high = entries.count
    while low < high {
        let middle = (low + high) >> 1
        if entries[middle].startTime < time { low = middle + 1 } else { high = middle }
    }
    return low
}

func findAlternatesForSortedStartTimes(_ startTimes: [Double], _ entries: [TimedTextEntry]) -> [String?] {
    var translations: [String?] = startTimes.map { _ in nil }
    if startTimes.isEmpty || entries.isEmpty { return translations }

    struct Candidate { let line: Int; let entry: Int; let diff: Double }
    var candidates: [Candidate] = []
    for (line, startTime) in startTimes.enumerated() {
        let lo = lowerBoundByStartTime(entries, startTime - alternateMatchWindow)
        for entry in lo..<entries.count where entries[entry].startTime < startTime + alternateMatchWindow {
            let diff = abs(entries[entry].startTime - startTime)
            if diff < alternateMatchWindow {
                candidates.append(Candidate(line: line, entry: entry, diff: diff))
            }
        }
    }
    candidates.sort { a, b in
        if a.diff != b.diff { return a.diff < b.diff }
        if a.line != b.line { return a.line < b.line }
        return a.entry < b.entry
    }
    var lineTaken = [Bool](repeating: false, count: startTimes.count)
    var entryTaken = [Bool](repeating: false, count: entries.count)
    for c in candidates {
        if lineTaken[c.line] || entryTaken[c.entry] { continue }
        lineTaken[c.line] = true
        entryTaken[c.entry] = true
        translations[c.line] = entries[c.entry].text
    }
    return translations
}

/// 收尾：间奏补齐（对齐 finalizeParsedLyricLines；渲染提示按需由 buildLineRenderHints 推导）
func finalizeParsedLines(_ lines: [LyricLine], includeInterludes: Bool = true) -> [LyricLine] {
    includeInterludes ? attachInterludes(lines) : lines
}
