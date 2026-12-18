import Foundation

// MARK: - 关键词着色（对齐上游 wordColoring.ts）

public enum WordColorCjkMatchMode: String {
    case targetContainsToken = "target-contains-token"
    case bidirectionalContains = "bidirectional-contains"
    case exact
}

public enum WordColoring {

    private static func normalize(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// 解析单词着色：CJK 按包含/双向包含/精确，西文按归一化词元匹配；无命中回退 fallback。
    public static func resolveWordColor(_ wordText: String,
                                        wordColors: [Theme.WordColor]?,
                                        fallbackColor: String,
                                        cjkMatchMode: WordColorCjkMatchMode = .targetContainsToken) -> String {
        guard let wordColors, !wordColors.isEmpty else { return fallbackColor }
        let clean = wordText.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return fallbackColor }

        let matched = wordColors.first { entry in
            let target = entry.word.trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else { return false }
            if isCJKText(clean) {
                switch cjkMatchMode {
                case .exact: return target == clean
                case .bidirectionalContains: return target.contains(clean) || clean.contains(target)
                case .targetContainsToken: return target.contains(clean)
                }
            }
            let targetWords = target.components(separatedBy: .whitespaces).map(normalize).filter { !$0.isEmpty }
            let current = normalize(clean)
            return !current.isEmpty && targetWords.contains(current)
        }
        return matched?.color ?? fallbackColor
    }
}
