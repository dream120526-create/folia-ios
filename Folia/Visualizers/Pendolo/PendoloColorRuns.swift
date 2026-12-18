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
