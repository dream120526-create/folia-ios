import Foundation

// MARK: - 云阶防重叠（对齐上游 partita/partitaOverlap.ts + glowWordOverlap.ts）
// 相邻词、相邻行成对算，按它们实际朝对方伸出多少留出刚好不碰的距离。
// 词宽按 em 给（字号由 clamp 决定），词的随机偏移是 px，两种单位分开算。

/// 上游 GLOW_WORD_LINE_HEIGHT（glowWordOverlap.ts:8）。
public let partitaGlowWordLineHeight = 1.22
private let glyphHeightEm = 1.0
private let glowWordActiveScale = 1.4
private let passedTurnSamples = 8

/// 上游 WORD_GAP / BREATH_EM / WORD_GAP_EM_AT_MOST / CHUNK_PADDING_Y（partitaOverlap.ts:11-23）。
public let partitaWordGapRem = 0.8
private let breathEm = 0.05
private let wordGapEmAtMost = 0.8
private let chunkPaddingYRem = 0.2

public struct PartitaGlowPose: Equatable, Sendable {
    public var scale: Double
    public var rotate: Double
    public var passedRotate: Double
}

private func reachAt(width: Double, glyphHeight: Double, scale: Double, rotateDeg: Double) -> (halfWidth: Double, halfHeight: Double) {
    let radians = rotateDeg * Double.pi / 180
    let cos = abs(Foundation.cos(radians))
    let sin = abs(Foundation.sin(radians))
    let halfWidth = scale * (width * cos + glyphHeight * sin) / 2
    let halfHeight = scale * (glyphHeight * cos + width * sin) / 2
    return (halfWidth, halfHeight)
}

/// 上游 getGlowWordReach（glowWordOverlap.ts:66-77）：活动态 + 经过态最宽包络。
public func getGlowWordReach(width: Double, fontSize: Double, pose: PartitaGlowPose) -> (halfWidth: Double, halfHeight: Double) {
    let glyphHeight = fontSize * glyphHeightEm
    let active = reachAt(width: width, glyphHeight: glyphHeight,
                        scale: pose.scale * glowWordActiveScale, rotateDeg: pose.rotate)
    var halfWidth = active.halfWidth
    var halfHeight = active.halfHeight
    for step in 0...passedTurnSamples {
        let passed = reachAt(width: width, glyphHeight: glyphHeight, scale: pose.scale,
                             rotateDeg: pose.rotate + pose.passedRotate * Double(step) / Double(passedTurnSamples))
        halfWidth = max(halfWidth, passed.halfWidth)
        halfHeight = max(halfHeight, passed.halfHeight)
    }
    return (halfWidth, halfHeight)
}

/// 上游 getGlowWordPairGap（glowWordOverlap.ts:96-109）：两词之间刚好不碰的间距（em）。
public func getGlowWordPairGap(firstWidth: Double, firstPose: PartitaGlowPose, firstOffsetX: Double,
                               secondWidth: Double, secondPose: PartitaGlowPose, secondOffsetX: Double,
                               fontSize: Double, direction: String) -> Double {
    let firstReach = getGlowWordReach(width: firstWidth, fontSize: fontSize, pose: firstPose)
    let secondReach = getGlowWordReach(width: secondWidth, fontSize: fontSize, pose: secondPose)
    let towardEachOther = direction == "rtl"
        ? secondOffsetX - firstOffsetX
        : firstOffsetX - secondOffsetX
    return (firstReach.halfWidth - firstWidth / 2)
        + (secondReach.halfWidth - secondWidth / 2)
        + towardEachOther
}

/// 上游 PartitaOverlapRow（partitaOverlap.ts:26-31）。
public struct PartitaOverlapRow: Equatable, Sendable {
    public var widthsEm: [Double]
    public var wordConfigs: [PartitaWordConfig]
    public var config: PartitaWordConfig
    public var rtl: Bool
}

/// 上游 PartitaRowSpacing（partitaOverlap.ts:34-38）：每个词的词距、行首/行尾外边距。
public struct PartitaRowSpacing: Equatable, Sendable {
    public var wordGapEm: [Double]
    public var gapPx: [Double]
    public var marginTopEm: Double?
    public var marginBottomEm: Double
    public var topEm: Double
    public var topPx: Double
    public var bottomEm: Double
    public var bottomPx: Double
}

private func rowReach(_ row: PartitaOverlapRow) -> (topEm: Double, bottomEm: Double, topPx: Double, bottomPx: Double) {
    var topEm = -Double.infinity
    var bottomEm = -Double.infinity
    var topPx = -Double.infinity
    var bottomPx = -Double.infinity
    var rowWidthEm = 0.0
    row.wordConfigs.enumerated().forEach { index, wordConfig in
        let widthEm = row.widthsEm[index]
        let reach = getGlowWordReach(width: widthEm, fontSize: 1, pose: PartitaGlowPose(
            scale: wordConfig.scale, rotate: wordConfig.rotate, passedRotate: wordConfig.passedRotate))
        let overHeight = reach.halfHeight - partitaGlowWordLineHeight / 2
        topEm = max(topEm, overHeight)
        bottomEm = max(bottomEm, overHeight)
        topPx = max(topPx, -wordConfig.y)
        bottomPx = max(bottomPx, wordConfig.y)
        rowWidthEm += max(widthEm, 2 * reach.halfWidth) + wordGapEmAtMost
    }
    let turnEm = rowWidthEm / 2 * abs(Foundation.sin(row.config.rotate * Double.pi / 180))
    return (topEm + turnEm, bottomEm + turnEm, topPx, bottomPx)
}

/// 上游 getPartitaOverlapSpacing（partitaOverlap.ts:71-102）：一列 chunk 自上而下的间距。
public func getPartitaOverlapSpacing(rows: [PartitaOverlapRow]) -> [PartitaRowSpacing] {
    let reaches = rows.map(rowReach)

    return rows.enumerated().map { rowIndex, row in
        let direction = row.rtl ? "rtl" : "ltr"
        let wordGapEm: [Double] = row.wordConfigs.enumerated().map { index, wordConfig in
            guard index + 1 < row.wordConfigs.count else { return partitaWordGapRem }
            let next = row.wordConfigs[index + 1]
            let gapEm = getGlowWordPairGap(
                firstWidth: row.widthsEm[index], firstPose: PartitaGlowPose(
                    scale: wordConfig.scale, rotate: wordConfig.rotate, passedRotate: wordConfig.passedRotate),
                firstOffsetX: wordConfig.x,
                secondWidth: row.widthsEm[index + 1], secondPose: PartitaGlowPose(
                    scale: next.scale, rotate: next.rotate, passedRotate: next.passedRotate),
                secondOffsetX: next.x, fontSize: 1, direction: direction)
            // 上游 CSS max(WORD_GAP, gapEm + BREATH + gapPx)：词距不得低于 WORD_GAP 下限（partitaWordGapRem）。
            return max(partitaWordGapRem, gapEm + breathEm)
        }
        let gapPx: [Double] = row.wordConfigs.enumerated().map { index, wordConfig in
            guard index + 1 < row.wordConfigs.count else { return 0 }
            let next = row.wordConfigs[index + 1]
            return row.rtl ? next.x - wordConfig.x : wordConfig.x - next.x
        }

        let reach = reaches[rowIndex]
        let below: (topEm: Double, bottomEm: Double, topPx: Double, bottomPx: Double)?
            = rowIndex + 1 < reaches.count ? reaches[rowIndex + 1] : nil
        let marginBottomEm: Double
        if let below {
            let needed = reach.bottomEm + below.topEm + breathEm - 2 * chunkPaddingYRem
            marginBottomEm = max(row.config.marginBottomRem, needed)
        } else {
            let needed = reach.bottomEm - chunkPaddingYRem
            marginBottomEm = max(row.config.marginBottomRem, needed)
        }
        let marginTopEm: Double? = rowIndex == 0
            ? max(0, reach.topEm - chunkPaddingYRem)
            : nil

        return PartitaRowSpacing(
            wordGapEm: wordGapEm, gapPx: gapPx,
            marginTopEm: marginTopEm, marginBottomEm: marginBottomEm,
            topEm: reach.topEm, topPx: reach.topPx,
            bottomEm: reach.bottomEm, bottomPx: reach.bottomPx)
    }
}
