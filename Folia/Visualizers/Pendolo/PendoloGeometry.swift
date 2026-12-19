import Foundation

// MARK: - 时计表盘几何（对齐上游 pendoloGeometry.ts）
// 歌词沿擒纵弧排布；焦点句角度 0（朝右），后续句向下弯（正角），过去句向上弯（负角）。

public struct PendoloLineItem: Equatable, Sendable {
    public var line: LyricLine
    public var index: Int
    public var angleRad: Double
    public var angleDeg: Double
    public var x: Double
    public var y: Double
    public var isActive: Bool
    public var distanceFromActive: Int
    public var alpha: Double
    public var scale: Double
}

/// 上游 resolvePendoloWheelCenterX（geometry.ts:20-24）：镜像时从右边缘量。
public func resolvePendoloWheelCenterX(viewportWidth: Double, tuning: PendoloTuning) -> Double {
    tuning.mirrorLayout
        ? viewportWidth * (1 - tuning.wheelCenterX)
        : viewportWidth * tuning.wheelCenterX
}

/// 上游 calculatePendoloWheelLayout（geometry.ts:29-124）。
public func calculatePendoloWheelLayout(
    lines: [LyricLine],
    targetLineIndex: Int,
    escapementAngleOffsetRad: Double,
    viewportWidth: Double,
    viewportHeight: Double,
    tuning: PendoloTuning,
    radiusOffsetPx: Double = 0,
    lineBlockHeights: [Double]? = nil
) -> [PendoloLineItem] {
    let mirrored = tuning.mirrorLayout
    let centerX = resolvePendoloWheelCenterX(viewportWidth: viewportWidth, tuning: tuning)
    let sideSign = mirrored ? -1.0 : 1.0
    let centerY = viewportHeight * tuning.wheelCenterY
    let baseRadius = min(viewportWidth, viewportHeight) * tuning.arcRadius + radiusOffsetPx

    let totalArcRad = tuning.arcAngleDeg * Double.pi / 180
    let visibleWindowCount = 9
    let angleStepRad = totalArcRad / max(1, Double(visibleWindowCount - 1))

    let hasActive = targetLineIndex >= 0 && targetLineIndex < lines.count
    let activeIndex = hasActive ? targetLineIndex : -1
    let count = lines.count
    guard count > 0 else { return [] }

    let centerRef = max(0, min(count - 1, Int(Foundation.floor(targetLineIndex >= 0 ? Double(targetLineIndex) : 0))))
    let windowStart = max(0, centerRef - 8)
    let windowEnd = min(count - 1, centerRef + 8)
    var visualAngles: [Int: Double] = [:]

    if targetLineIndex >= windowStart && targetLineIndex <= windowEnd {
        visualAngles[targetLineIndex] = 0
        if targetLineIndex < windowEnd {
            for index in (targetLineIndex + 1)...windowEnd {
                let prevH = lineBlockHeights?[index - 1] ?? 0
                let curH = lineBlockHeights?[index] ?? 0
                let spacing = max(angleStepRad, (prevH + curH + 24.0) / (2.0 * baseRadius))
                visualAngles[index] = (visualAngles[index - 1] ?? 0) + spacing
            }
        }
        if targetLineIndex > windowStart {
            for index in stride(from: targetLineIndex - 1, through: windowStart, by: -1) {
                let nextH = lineBlockHeights?[index + 1] ?? 0
                let curH = lineBlockHeights?[index] ?? 0
                let spacing = max(angleStepRad, (nextH + curH + 24.0) / (2.0 * baseRadius))
                visualAngles[index] = (visualAngles[index + 1] ?? 0) - spacing
            }
        }
    }

    var items: [PendoloLineItem] = []
    for i in windowStart...windowEnd {
        let line = lines[i]
        let distanceIndex = i - targetLineIndex
        let rawAngleRad = (visualAngles[i] ?? Double(distanceIndex) * angleStepRad) + escapementAngleOffsetRad

        // 只渲染右半圆（焦点轴 ±90°）。
        if abs(rawAngleRad) >= Double.pi / 2 { continue }

        let x = centerX + sideSign * baseRadius * Foundation.cos(rawAngleRad)
        let y = centerY + baseRadius * Foundation.sin(rawAngleRad)

        let isActive = hasActive && i == activeIndex
        let absDistance = abs(distanceIndex)
        let alpha = max(0.12, Foundation.pow(Foundation.cos(rawAngleRad * 0.75), 2.5) * (1 - Double(absDistance) * 0.18))
        let scale = isActive ? tuning.activeScale : max(0.7, 1 - Double(absDistance) * 0.08)

        items.append(PendoloLineItem(
            line: line, index: i, angleRad: rawAngleRad,
            angleDeg: rawAngleRad * 180 / Double.pi, x: x, y: y,
            isActive: isActive, distanceFromActive: absDistance, alpha: alpha, scale: scale))
    }
    return items
}
