import Foundation
import NaturalLanguage
import CoreFoundation

// MARK: - 整行分词（对齐上游 utils/lyrics/wordSegmentation 与 icuFolia 语义）
// iOS 用 NaturalLanguage NLTokenizer（中文按词、西文按空格/词元、日文按词）；
// 用户保存的 wordSegments 优先；自动分词结果写 autoWordSegments，供动画排版。

public enum LyricSegmentation {

    /// 返回该行最终分词：用户词表 > 自动分词；并把自动分词回填到 autoWordSegments。
    public static func segments(for line: LyricLine) -> [String] {
        if let user = line.wordSegments, !user.isEmpty,
           user.joined().count == line.fullText.count {
            return user
        }
        let auto = segmentAutomatically(line.fullText)
        return auto
    }

    /// 计算自动分词（不回写模型）。
    public static func segmentAutomatically(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 纯 CJK 且 NLTokenizer 切不出词元时，按字形兜底逐字（对齐上游按字权重）
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = trimmed
        var tokens: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let token = String(trimmed[range])
            if !token.trimmingCharacters(in: .whitespaces).isEmpty {
                tokens.append(token)
            }
            return true
        }

        if tokens.isEmpty {
            // 兜底：CFStringTokenizer 按语言环境再试一次
            let cfString = trimmed as CFString
            let cfTokenizer = CFStringTokenizerCreate(nil, cfString, CFRangeMake(0, CFStringGetLength(cfString)),
                                                      kCFStringTokenizerUnitWord, Locale.current as CFLocale)
            var range = CFRangeMake(0, 0)
            while CFStringTokenizerAdvanceToNextToken(cfTokenizer) != CFStringTokenizerTokenType(rawValue: 0) {
                range = CFStringTokenizerGetCurrentTokenRange(cfTokenizer)
                guard range.location >= 0, range.location + range.length <= trimmed.utf16.count else { continue }
                let start = String.Index(utf16Offset: range.location, in: trimmed)
                let end = String.Index(utf16Offset: range.location + range.length, in: trimmed)
                let token = String(trimmed[start..<end])
                if !token.trimmingCharacters(in: .whitespaces).isEmpty { tokens.append(token) }
            }
        }

        // 仍为空（纯 CJK 单字串）：逐字切分
        if tokens.isEmpty {
            tokens = splitLyricGraphemes(trimmed)
        }
        return tokens
    }

    /// 把自动分词回填到一行（若用户词表缺失）。
    public static func applyAutoSegments(_ line: LyricLine) -> LyricLine {
        var copy = line
        if copy.wordSegments == nil || copy.wordSegments?.isEmpty == true {
            copy.autoWordSegments = segmentAutomatically(line.fullText)
        }
        return copy
    }
}
