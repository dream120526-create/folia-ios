import Foundation

// MARK: - 歌词分段（对齐上游 paragraphStructure.ts）
// 空隙中位数 × 2.5 定阈值、元数据变化切段、超限段落在最大空隙处切开、按副歌/时长/词数/标点分类。

public enum ParagraphKind: String { case breath, verse, lift, chorus, breakKind, outro }
public enum ParagraphBoundary: String {
    case songStart, timeGap, metadata, durationCap, lineCap, intro, instrumental
}

public struct StructureLine {
    public var sourceIndex: Int
    public var line: LyricLine
    public var renderEndTime: Double
}

public struct ParagraphStructureParams {
    public var gapMultiplier: Double
    public var gapMin: Double
    public var gapMax: Double
    public var maxLines: Int
    public var maxDuration: Double
    public var recursiveSplit: Bool
    public init(gapMultiplier: Double = 2.5, gapMin: Double = 1.25, gapMax: Double = 3.5,
                maxLines: Int = 6, maxDuration: Double = 18, recursiveSplit: Bool = true) {
        self.gapMultiplier = gapMultiplier; self.gapMin = gapMin; self.gapMax = gapMax
        self.maxLines = maxLines; self.maxDuration = maxDuration; self.recursiveSplit = recursiveSplit
    }
}

public struct ParagraphDraft {
    public var lines: [StructureLine]
    public var boundary: ParagraphBoundary
}

public enum ParagraphStructure {

    public static let defaultParams = ParagraphStructureParams()

    public static func buildStructureLines(_ lines: [LyricLine]) -> [StructureLine] {
        lines.enumerated().map { index, line in
            let nextStart = lines[safe: index + 1]?.startTime ?? .infinity
            let renderEnd = max(line.startTime, min(lineRenderEndTime(line), nextStart))
            return StructureLine(sourceIndex: index, line: line, renderEndTime: renderEnd)
        }
    }

    public static func gapThreshold(_ lines: [LyricLine], params: ParagraphStructureParams = defaultParams) -> Double {
        var gaps: [Double] = []
        for index in 1..<lines.count {
            let gap = lines[index].startTime - min(lineRenderEndTime(lines[index - 1]), lines[index].startTime)
            if gap > 0 { gaps.append(gap) }
        }
        let median = median(gaps)
        return clamp(median * params.gapMultiplier, params.gapMin, params.gapMax)
    }

    private static func metadataChanged(_ previous: LyricLine, _ next: LyricLine) -> Bool {
        let blockChanged = previous.blockIndex != nil && next.blockIndex != nil && previous.blockIndex != next.blockIndex
        let partChanged = previous.songPart != nil && next.songPart != nil && previous.songPart != next.songPart
        return blockChanged || partChanged
    }

    public static func draftParagraphs(_ lines: [StructureLine], threshold: Double,
                                       params: ParagraphStructureParams = defaultParams) -> [ParagraphDraft] {
        var drafts: [ParagraphDraft] = []
        var current = ParagraphDraft(lines: [], boundary: .songStart)
        for (index, entry) in lines.enumerated() {
            let previous = lines[safe: index - 1]
            let gap = previous.map { entry.line.startTime - $0.renderEndTime } ?? 0
            let boundary: ParagraphBoundary?
            if let previous, metadataChanged(previous.line, entry.line) {
                boundary = .metadata
            } else if let previous, gap >= threshold {
                boundary = .timeGap
            } else { boundary = nil }
            if let boundary, !current.lines.isEmpty {
                drafts.append(contentsOf: splitOversized(current, params: params))
                current = ParagraphDraft(lines: [], boundary: boundary)
            }
            current.lines.append(entry)
        }
        if !current.lines.isEmpty { drafts.append(contentsOf: splitOversized(current, params: params)) }
        return drafts
    }

    private static func splitOversized(_ draft: ParagraphDraft, params: ParagraphStructureParams) -> [ParagraphDraft] {
        var output: [ParagraphDraft] = []
        var remaining = draft.lines
        var boundary = draft.boundary
        var guardCounter = 0
        while remaining.count > params.maxLines
            || (remaining.count > 1 && (remaining.last!.renderEndTime - remaining.first!.line.startTime) > params.maxDuration) {
            guardCounter += 1
            if guardCounter > 1000 { break }
            let candidates = remaining.dropFirst(2).dropLast().enumerated().map { offset, line in
                (splitIndex: offset + 2, gap: line.line.startTime - remaining[offset + 1].renderEndTime)
            }
            let valid = candidates.filter { !$0.gap.isNaN }
            let rawSplit = valid.sorted { $0.gap > $1.gap }.first?.splitIndex ?? min(4, remaining.count - 1)
            let splitIndex = max(1, rawSplit)
            let head = ParagraphDraft(lines: Array(remaining.prefix(splitIndex)), boundary: boundary)
            output.append(contentsOf: params.recursiveSplit ? splitOversized(head, params: params) : [head])
            remaining = Array(remaining.dropFirst(splitIndex))
            boundary = output.last!.lines.count >= params.maxLines ? .lineCap : .durationCap
        }
        output.append(ParagraphDraft(lines: remaining, boundary: boundary))
        return output
    }

    public static func classify(_ lines: [StructureLine], index: Int, total: Int) -> ParagraphKind {
        if lines.contains(where: { $0.line.isChorus == true || ($0.line.songPart ?? "").range(of: "chorus|副歌", options: .regularExpression) != nil }) {
            return .chorus
        }
        if lines.contains(where: { ($0.line.songPart ?? "").range(of: "bridge|break|間奏|ブリッジ", options: .regularExpression) != nil }) {
            return .breakKind
        }
        if index == total - 1 { return .outro }
        let duration = lines.last!.renderEndTime - lines.first!.line.startTime
        let segmentCount = lines.reduce(0) { sum, item in sum + LyricSegmentation.segmentAutomatically(item.line.fullText).count }
        let punctuationCount = lines.reduce(0) { sum, item in
            sum + (item.line.fullText.range(of: "[!?！？…]", options: .regularExpression) != nil ? 1 : 0)
        }
        if duration <= 3.5 || segmentCount <= 3 { return .breath }
        if punctuationCount >= 2 || Double(segmentCount) / max(duration, 1.0) > 2.5 { return .lift }
        return .verse
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0.5 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? ((sorted[middle - 1] + sorted[middle]) / 2) : sorted[middle]
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
