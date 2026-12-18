import Foundation

// MARK: - 云阶排版（对齐上游 partita/partitaLayout.ts）
// 把当前行切成若干 chunk 排进一列，算出每个词的偏移 / 旋转 / 缩放，并按 key 缓存。

/// 上游 WordLayoutConfig（partitaLayout.ts:12-21）。
public struct PartitaWordConfig: Equatable, Sendable {
    public var id: String
    public var x: Double
    public var y: Double
    public var rotate: Double
    public var scale: Double
    public var marginBottomRem: Double
    public var alignSelf: String
    public var passedRotate: Double
}

/// 一列中的一个 chunk（上游 PartitaColumn.words 元素）。
public struct PartitaChunk: Equatable, Sendable {
    public var words: [LyricWord]
    public var displayWords: [LyricWord]
    public var config: PartitaWordConfig
    public var order: Int
    public var rowIndex: Int
}

public struct PartitaColumn: Equatable, Sendable {
    public var id: String
    public var words: [PartitaChunk]
}

public struct PartitaSequentialLayout: Equatable, Sendable {
    public var columns: [PartitaColumn]
    public var totalGraphemes: Int
    public var perspective: Double
    public var columnGapRem: Double

    public static let empty = PartitaSequentialLayout(
        columns: [], totalGraphemes: 0, perspective: 1000, columnGapRem: 1.6)
}

// 上游 PARTITA_LAYOUT_CACHE_LIMIT = 48（partitaLayout.ts:59）。
private let PARTITA_LAYOUT_CACHE_LIMIT = 48
// 上游 PARTITA_PREHEAT_WINDOW（partitaLayout.ts:62-65）：预热提前量。
public let partitaPreheatWindow = (minLead: 0.18, maxLead: 1.2)

private let partitaCJKRegex = try? NSRegularExpression(
    pattern: #"[\u{4e00}-\u{9fa5}\u{3040}-\u{30ff}\u{ac00}-\u{d7af}]"#)

func partitaIsCJK(_ text: String) -> Bool {
    guard let regex = partitaCJKRegex else { return false }
    let range = NSRange(location: 0, length: text.utf16.count)
    return regex.firstMatch(in: text, range: range) != nil
}

/// 上游 splitGraphemes（partitaLayout.ts:71-77）：Swift 的 Character 即字形簇。
func partitaSplitGraphemes(_ text: String) -> [String] {
    guard !text.isEmpty else { return [] }
    return Array(text).map { String($0) }
}

/// 上游 resolveLyricTextDirection：阿拉伯语 / 希伯来语 / 维语等脚本判为 RTL。
func partitaIsRTL(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        if (scalar.value >= 0x0590 && scalar.value <= 0x05FF)
            || (scalar.value >= 0x0600 && scalar.value <= 0x06FF)
            || (scalar.value >= 0x0750 && scalar.value <= 0x077F)
            || (scalar.value >= 0xFB50 && scalar.value <= 0xFDFF)
            || (scalar.value >= 0xFE70 && scalar.value <= 0xFEFF) {
            return true
        }
    }
    return false
}

private func partitaClamp(_ value: Double, _ min: Double, _ max: Double) -> Double {
    Swift.max(Swift.min, Swift.min(Swift.max, value))
}

// MARK: - 词级随机偏移（上游 buildPartitaWordConfigs，partitaLayout.ts:97-125）

/// 每个显示词在 chunk 内的小随机偏移 / 旋转 / 漂移（chunk 位置挂在容器上）。
public func buildPartitaWordConfigs(displayWords: [LyricWord], rowConfig: PartitaWordConfig,
                                    intensity: String) -> [PartitaWordConfig] {
    let isCalm = intensity == "calm"
    let isChaotic = intensity == "chaotic"
    let baseSpread = isChaotic ? 15 : isCalm ? 0 : 6
    let baseRotate = isChaotic ? 8 : isCalm ? 0 : 3

    let firstStart = displayWords.first?.startTime ?? 0
    return displayWords.enumerated().map { idx, _ in
        let wordSeed = firstStart + Double(idx) * 7.13
        let random = { (offset: Double) -> Double in
            let x = Foundation.sin(wordSeed + offset) * 10000
            return x - Foundation.floor(x)
        }
        return PartitaWordConfig(
            id: "\(rowConfig.id)-w\(idx)",
            x: (random(1) - 0.5) * Double(baseSpread) * 2,
            y: (random(2) - 0.5) * Double(baseSpread) * 2,
            rotate: (random(3) - 0.5) * Double(baseRotate) * 2,
            scale: rowConfig.scale,
            marginBottomRem: 0,
            alignSelf: "auto",
            passedRotate: (random(8) - 0.5) * 20
        )
    }
}

// MARK: - 顺序分栏（上游 buildSequentialColumns，partitaLayout.ts:139-249）

public func buildPartitaSequentialLayout(line: LyricLine, theme: Theme,
                                         windowHeight: Double, tuning: PartitaTuning) -> PartitaSequentialLayout {
    let intensity = theme.animationIntensity
    let isChaotic = intensity == "chaotic"
    let isCalm = intensity == "calm"

    let cleaned = line.fullText.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
    let totalGraphemes = max(partitaSplitGraphemes(cleaned).count, line.words.count, 1)

    // 上游 buildPostLyricLayoutUnits：语义分词由 Lyrics 模块提供；这里以 LyricWord 为单位。
    let layoutUnits = line.words

    let baseRowHeight = 100.0
    let availableHeight = windowHeight * 0.65
    let targetRowCount = max(1, Int(Foundation.floor(availableHeight / baseRowHeight)))
    let actualRowCount = min(layoutUnits.count, targetRowCount)

    var seed = line.startTime
    let random = { () -> Double in
        let x = Foundation.sin(seed) * 10000
        seed += 1
        return x - Foundation.floor(x)
    }

    // 切分 chunks：长度故意不均，避免手写乐谱感被均分破坏（partitaLayout.ts:170-192）。
    var chunks: [[LyricWord]] = []
    var remainingUnits = layoutUnits.count
    var remainingChunks = actualRowCount
    var unitIndex = 0
    for c in 0..<actualRowCount {
        let isLastChunk = c == actualRowCount - 1
        let avg = Double(remainingUnits) / Double(remainingChunks)
        var chunkLength: Int
        if isLastChunk {
            chunkLength = remainingUnits
        } else {
            let upper = Int(Foundation.ceil(avg * 1.5))
            let lower = 1
            let randVal = random()
            chunkLength = Swift.max(lower, Swift.min(upper, Int(Foundation.round(avg + (randVal - 0.5) * avg))))
        }
        chunkLength = max(1, min(chunkLength, remainingUnits - (remainingChunks - 1)))
        chunks.append(Array(layoutUnits[unitIndex..<(unitIndex + chunkLength)]))
        unitIndex += chunkLength
        remainingUnits -= chunkLength
        remainingChunks -= 1
    }

    var currentWords: [PartitaChunk] = []
    chunks.enumerated().forEach { rowIndex, chunkWords in
        let displayWords = chunkWords
        guard !chunkWords.isEmpty else { return }

        let graphemeCount = isChaotic
            ? partitaSplitGraphemes(chunkWords.map { $0.text.trimmingCharacters(in: .whitespaces) }
                .joined().replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)).count
            : 0
        let rowBias = Double(rowIndex - (actualRowCount - 1)) / 2
        let isStaggeredLeft = rowIndex % 2 == 0

        // Stagger：云阶核心动作。位置错落成序列，但仍读得出是同一行。
        let staggerMagnitude = tuning.staggerMin + random() * max(tuning.staggerMax - tuning.staggerMin, 0)
        let staggerX = isStaggeredLeft ? -staggerMagnitude : staggerMagnitude
        let staggerScale = isCalm ? 1 : 0.8 + random() * 0.9

        let config = PartitaWordConfig(
            id: "\(rowIndex)-\(chunkWords[0].startTime)",
            x: staggerX,
            y: isCalm ? 0 : rowBias * 2.5,
            rotate: isChaotic ? (isStaggeredLeft ? -3 : 3) : 0,
            scale: (isChaotic ? 1 + min(Double(graphemeCount) * 0.01, 0.05) : 1) * staggerScale,
            marginBottomRem: isChaotic ? 0.4 : 0.6,
            alignSelf: "center",
            passedRotate: (rowIndex % 2 == 0 ? 1 : -1) * (isChaotic ? 6 : 3)
        )
        currentWords.append(PartitaChunk(
            words: chunkWords, displayWords: displayWords, config: config,
            order: rowIndex, rowIndex: rowIndex))
    }

    var columns: [PartitaColumn] = []
    if !currentWords.isEmpty {
        columns.append(PartitaColumn(id: "column-\(line.startTime)-0", words: currentWords))
    }

    return PartitaSequentialLayout(
        columns: columns,
        totalGraphemes: totalGraphemes,
        perspective: intensity == "chaotic" ? 720 : 1000,
        columnGapRem: 2
    )
}

// MARK: - 缓存（上游 PartitaLayoutCache，partitaLayout.ts:278-307）

public func buildPartitaLayoutCacheKey(line: LyricLine, theme: Theme,
                                       windowHeight: Double, tuning: PartitaTuning) -> String {
    let heightBucket = Int(Foundation.round(windowHeight / 24))
    return [
        "semantic-layout-v1",
        String(line.startTime), String(line.endTime),
        String(line.words.count), line.fullText,
        theme.animationIntensity, theme.fontWeight.map { String($0) } ?? "auto",
        String(heightBucket),
        String(tuning.staggerMin), String(tuning.staggerMax),
        tuning.showGuideLines ? "1" : "0", tuning.useSemanticLayout ? "1" : "0",
    ].joined(separator: "|")
}

/// 有界 LRU 缓存：同一次预热窗口内时间更新反复请求同一布局，不重复构建。
public final class PartitaLayoutCache: Sendable {
    private let lock = NSLock()
    private var layouts: [String: PartitaSequentialLayout] = [:]
    private var lastRequest: (line: LyricLine, theme: Theme, windowHeight: Double,
                             tuning: PartitaTuning, layout: PartitaSequentialLayout)?

    public init() {}

    public func getOrBuild(line: LyricLine, theme: Theme, windowHeight: Double,
                           tuning: PartitaTuning) -> PartitaSequentialLayout {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastRequest,
           last.line == line, last.theme == theme,
           last.windowHeight == windowHeight, last.tuning == tuning {
            return last.layout
        }
        let key = buildPartitaLayoutCacheKey(line: line, theme: theme,
                                              windowHeight: windowHeight, tuning: tuning)
        let layout: PartitaSequentialLayout
        if let cached = layouts[key] {
            layout = cached
        } else {
            layout = buildPartitaSequentialLayout(line: line, theme: theme,
                                                  windowHeight: windowHeight, tuning: tuning)
            if layouts.count >= PARTITA_LAYOUT_CACHE_LIMIT {
                layouts.removeAll(keepingCapacity: true)
            }
            layouts[key] = layout
        }
        lastRequest = (line, theme, windowHeight, tuning, layout)
        return layout
    }
}
