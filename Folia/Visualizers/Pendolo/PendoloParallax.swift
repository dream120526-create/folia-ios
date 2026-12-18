import Foundation

// MARK: - 时计分层视差高度（对齐上游 pendoloParallax.ts）
// 表盘倾斜时，每一层按离表盘平面的高度浮起；高度按轮盘半径比例给，再乘视差强度。

/// 表盘平面：中心渐变、封面、外圈刻度环。
public let pendoloDialFaceHeight = 0.0
/// 各轴最上层齿轮顶面高度（轮盘半径比例）。
public let pendoloMainSunTopHeight = 0.09
public let pendoloSecondTopHeight = 0.1
public let pendoloTransTopHeight = 0.14
/// 摆轮（最高齿轮）顶面高度。
public let pendoloBalanceTopHeight = 0.2
/// 歌词弧线层高度（与刻度针同高）。
public let pendoloLyricLayerHeight = 0.1
/// 摆轮主题图标高度（与摆轮顶面同高）。
public let pendoloBalanceIconHeight = pendoloBalanceTopHeight
/// 随拍叠加层高度（贴着刻度）。
public let pendoloBeatOverlayHeight = 0.02
/// 齿轮厚度（轮盘半径比例）。
public let pendoloGearThickness = 0.025
/// 部件 key 后缀：齿轮底面那圈齿形。
public let pendoloPartBaseSuffix = "#base"

/// 上游 PART_HEIGHTS（parallax.ts:17-38）。
private let partHeights: [(prefix: String, height: Double)] = [
    ("main-static", pendoloDialFaceHeight),
    ("main-jewel", pendoloMainSunTopHeight),
    ("main-ticks", 0.02),
    ("main-esc", 0.05),
    ("main-sun", pendoloMainSunTopHeight),
    ("idler", 0.08),
    ("second-spin", pendoloSecondTopHeight),
    ("second-spoke", pendoloSecondTopHeight),
    ("second-jewel", pendoloSecondTopHeight),
    ("planet-", 0.11),
    ("trans-spin", pendoloTransTopHeight),
    ("trans-jewel", pendoloTransTopHeight),
    ("balance-static", pendoloBalanceTopHeight),
    ("balance-gear", pendoloBalanceTopHeight),
    ("hairspring", pendoloBalanceTopHeight),
    ("axis", 0.1),
]

/// 上游 resolvePendoloPartHeight（parallax.ts:57-66）：未登记部件留在表盘平面。
public func resolvePendoloPartHeight(_ partKey: String) -> Double {
    if partKey.hasSuffix(pendoloPartBaseSuffix) {
        let top = resolvePendoloPartHeight(String(partKey.dropLast(pendoloPartBaseSuffix.count)))
        return max(0, top - pendoloGearThickness)
    }
    for entry in partHeights where partKey.hasPrefix(entry.prefix) {
        return entry.height
    }
    return pendoloDialFaceHeight
}
