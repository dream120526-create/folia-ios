import Foundation

// MARK: - 跨源歌词匹配评分（对齐上游 utils/lyrics/matchScore.ts / matchSimilarity.ts）
// 歌名规范化比对 + 时长差门槛 + 歌手比对；权重 title 45 / artist 25 / album 30，
// 组件未命中时身份分封顶 74，最终乘时长系数；自动匹配下限 75。
// 歌手别名（artistAliases）、标题括号译名别名按上游 sources.md 本期不接入，仅记录。

public struct LyricMatchTarget {
    public var title: String
    public var artist: String
    public var album: String?
    public var durationMs: Int?

    public init(title: String, artist: String, album: String? = nil, durationMs: Int? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
    }
}

public struct LyricMatchCandidate {
    public var title: String
    public var artist: String
    public var album: String?
    public var durationMs: Int?

    public init(title: String, artist: String, album: String? = nil, durationMs: Int? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
    }
}

public struct LyricMatchScoreResult {
    public var score: Int
    public var titleSimilarity: Double
    public var artistSimilarity: Double
    public var albumSimilarity: Double?
    public var durationMatched: Bool?
    public var titleMatched: Bool
    public var artistMatched: Bool
    public var albumMatched: Bool?
    public var identityMatched: Bool
    public var accepted: Bool
}

public enum LyricMatchScorer {
    /// 自动匹配最低分（对齐 AUTO_MATCH_MIN_SCORE）。
    public static let autoMatchMinScore = 75
    private static let titleMinSimilarity = 0.65
    private static let artistMinSimilarity = 0.5
    private static let albumMinSimilarity = 0.65
    private static let albumMissSimilarity = 0.5
    private static let componentMissCap = 74
    private static let weightTitle = 45.0
    private static let weightArtist = 25.0
    private static let weightAlbum = 30.0

    // MARK: 文本规范化

    private static func normalizeText(_ value: String) -> String {
        let lowered = value.lowercased()
        let stripped = lowered.replacingOccurrences(of: "[\\p{P}\\p{S}]", with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func normalizeTitle(_ value: String) -> String {
        var text = value
        // 去掉括号内 feat 与行尾 feat
        text = text.replacingOccurrences(of: "[\\(\\[（【]\\s*(feat|featuring|ft)\\.?\\s+[^\\)\\]）】]+[\\)\\]）】]",
                                         with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\b(feat|featuring|ft)\\.?\\s+.+$",
                                         with: "", options: .regularExpression)
        // 去掉括号内容（版本标记括号在 isSameTitleVersion 阶段再区分，本期不接入）
        text = text.replacingOccurrences(of: "[\\(\\[（【][^\\)\\]）】]*[\\)\\]）】]",
                                         with: " ", options: .regularExpression)
        return normalizeText(text)
    }

    // MARK: 相似度（对齐 normalizedTextSimilarity）

    private static func isSyllabicScalar(_ scalar: Unicode.Scalar) -> Bool {
        let code = scalar.value
        return (0x4E00...0x9FA5).contains(code)      // Han
            || (0xAC00...0xD7AF).contains(code)      // Hangul
            || (0x3040...0x30FF).contains(code)      // Hiragana / Katakana
    }

    private static func similarityParts(_ text: String) -> Set<String> {
        var parts = Set<String>()
        let compact = text.replacingOccurrences(of: " ", with: "")
        var run: [Unicode.Scalar] = []
        var runSyllabic = false

        func flush() {
            guard !run.isEmpty else { return }
            if runSyllabic {
                run.forEach { parts.insert(String($0)) }
            } else if run.count == 1 {
                parts.insert(String(run[0]))
            } else {
                for index in 1..<run.count {
                    parts.insert(String(run[index - 1]) + String(run[index]))
                }
            }
            run.removeAll()
        }

        for scalar in compact.unicodeScalars {
            let syllabic = isSyllabicScalar(scalar)
            if run.isEmpty {
                run = [scalar]; runSyllabic = syllabic
            } else if syllabic == runSyllabic {
                run.append(scalar)
            } else {
                flush()
                run = [scalar]; runSyllabic = syllabic
            }
        }
        flush()
        return parts
    }

    private static func normalizedSimilarity(_ n1: String, _ n2: String) -> Double {
        guard !n1.isEmpty, !n2.isEmpty else { return 0 }
        if n1 == n2 { return 1.0 }
        if n1.contains(n2) || n2.contains(n1) {
            return Double(min(n1.count, n2.count)) / Double(max(n1.count, n2.count))
        }
        let parts1 = similarityParts(n1)
        let parts2 = similarityParts(n2)
        var intersection = 0
        for part in parts1 where parts2.contains(part) { intersection += 1 }
        let union = parts1.count + parts2.count - intersection
        return union > 0 ? Double(intersection) / Double(union) : 0
    }

    // MARK: 歌手拆分

    private static let artistSeparatorRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "[,&、/;；，／＆]|\\b(?:feat|ft)\\b\\.?|\\bfeaturing\\b|与",
        options: [.caseInsensitive])

    private static func artistIdentities(_ text: String) -> [String] {
        let separator = artistSeparatorRegex
        let pieces = separator?.split(string: text) ?? [text]
        return pieces.map { normalizeText($0).replacingOccurrences(of: " ", with: "") }
            .filter { !$0.isEmpty }
    }

    private static func artistSimilarity(target: [String], candidate: [String]) -> Double {
        guard !target.isEmpty, !candidate.isEmpty else { return 0 }
        let matchCount = target.filter { a in candidate.contains(a) }.count
        let tokenSim = Double(matchCount) / Double(max(target.count, candidate.count))
        let oneName = target[0] == candidate[0]
            || Set(target) == Set(candidate)
        return oneName ? max(tokenSim, 0.7) : tokenSim
    }

    // MARK: 时长系数（对齐 calculateDurationScore）

    private static func durationScore(_ targetMs: Int?, _ candidateMs: Int?)
        -> (multiplier: Double, matched: Bool?) {
        guard let target = targetMs, target > 0,
              let candidate = candidateMs, candidate > 0 else {
            return (0.9, nil)
        }
        let diff = abs(target - candidate)
        if diff <= 1000 { return (1.0, true) }
        if diff <= 3000 { return (0.95, true) }
        if diff <= 5000 { return (0.75, false) }
        if diff <= 10000 { return (0.35, false) }
        return (0.1, false)
    }

    // MARK: 评分入口

    public static func score(target: LyricMatchTarget, candidate: LyricMatchCandidate) -> LyricMatchScoreResult {
        let targetArtistNames = artistIdentities(target.artist)
        let candidateArtistNames = artistIdentities(candidate.artist)
        let hasTargetArtist = !target.artist.trimmingCharacters(in: .whitespaces).isEmpty

        let titleSim = normalizedSimilarity(normalizeTitle(target.title), normalizeTitle(candidate.title))
        let writtenArtistSim = hasTargetArtist
            ? artistSimilarity(target: targetArtistNames, candidate: candidateArtistNames)
            : 1.0
        let artistSim = writtenArtistSim

        let hasTargetAlbum = !(target.album ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let hasSearchAlbum = !(candidate.album ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let albumSim: Double? = hasTargetAlbum && hasSearchAlbum
            ? normalizedSimilarity(normalizeTitle(target.album ?? ""), normalizeTitle(candidate.album ?? ""))
            : nil

        let duration = durationScore(target.durationMs, candidate.durationMs)

        let titleMatched = titleSim >= titleMinSimilarity
        let artistMatched = !hasTargetArtist || artistSim >= artistMinSimilarity
        let albumMatched: Bool? = !hasTargetAlbum ? nil
            : hasSearchAlbum ? (albumSim ?? 0) >= albumMinSimilarity : nil
        let identityMatched = artistMatched || (albumMatched == true)

        let albumScore: Double
        if !hasTargetAlbum {
            albumScore = weightAlbum
        } else {
            let sameRecordingElsewhere = hasTargetArtist && artistMatched && duration.matched == true
            let effectiveAlbumSim = sameRecordingElsewhere ? max(albumSim ?? 0, albumMissSimilarity) : (albumSim ?? 0)
            albumScore = effectiveAlbumSim * weightAlbum
        }

        let identityScore = titleSim * weightTitle + artistSim * weightArtist + albumScore
        let cappedIdentity = (!titleMatched || !identityMatched)
            ? min(identityScore, Double(componentMissCap))
            : identityScore
        let finalScore = cappedIdentity * duration.multiplier
        let score = Int(min(100, max(0, round(finalScore))))

        let accepted = score >= autoMatchMinScore && titleMatched && identityMatched
        return LyricMatchScoreResult(
            score: score,
            titleSimilarity: titleSim,
            artistSimilarity: artistSim,
            albumSimilarity: albumSim,
            durationMatched: duration.matched,
            titleMatched: titleMatched,
            artistMatched: artistMatched,
            albumMatched: albumMatched,
            identityMatched: identityMatched,
            accepted: accepted)
    }
}

private extension NSRegularExpression {
    func split(string: String) -> [String] {
        let range = NSRange(string.startIndex..., in: string)
        let matches = self.matches(in: string, range: range)
        var pieces: [String] = []
        var cursor = string.startIndex
        for match in matches {
            guard let matchRange = Range(match.range, in: string) else { continue }
            let lower = matchRange.lowerBound
            if cursor < lower { pieces.append(String(string[cursor..<lower])) }
            cursor = matchRange.upperBound
        }
        if cursor < string.endIndex { pieces.append(String(string[cursor...])) }
        return pieces.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
