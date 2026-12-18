import Foundation
import CoreGraphics

// MARK: - 发光词包络（对齐上游 glowWordOverlap.ts + glowWordVariants.ts）
// GlowWord 的放大、旋转、偏移都走 transform，不占排版位，所以放大的词会压到邻词；
// 这里算一个词画出时伸出排版框多少，各模式把它补成 margin。

public enum GlowWordOverlap {
    /// 词行框高（em），与 GlowWord.tsx 设置一致。
    public static let lineHeightEm: CGFloat = 1.22
    /// 字形高约 1em：词画出来的高度，而不是所在框的高度。
    public static let glyphHeightEm: CGFloat = 1
    /// passed 慢速旋转沿弧线采样的点数，最宽位置可能落在两端之间。
    public static let passedTurnSamples = 8
    /// active 态配置缩放再乘的放大倍数（对齐 GLOW_WORD_ACTIVE_SCALE）。
    public static let activeScale: CGFloat = 1.4
}

/// 词的变换姿势（布局变体从配置读出）。
public struct GlowWordPose {
    public var scale: CGFloat
    public var rotate: CGFloat
    public var passedRotate: CGFloat

    public init(scale: CGFloat, rotate: CGFloat, passedRotate: CGFloat) {
        self.scale = scale
        self.rotate = rotate
        self.passedRotate = passedRotate
    }
}

/// 一个词的排版位：框宽、变换姿势、x/y 偏移，同一单位制。
public struct GlowWordPlacement {
    public var width: CGFloat
    public var pose: GlowWordPose
    public var offset: CGPoint

    public init(width: CGFloat, pose: GlowWordPose, offset: CGPoint) {
        self.width = width
        self.pose = pose
        self.offset = offset
    }
}

/// 词伸出排版框四边的距离，不为负。
public struct GlowWordOverflow {
    public var left: CGFloat
    public var right: CGFloat
    public var top: CGFloat
    public var bottom: CGFloat
}

private func reachAt(width: CGFloat, glyphHeight: CGFloat, scale: CGFloat, rotateDeg: CGFloat)
    -> (halfWidth: CGFloat, halfHeight: CGFloat) {
    let radians = rotateDeg * .pi / 180
    let cos = abs(cos(radians))
    let sin = abs(sin(radians))
    let halfWidth = scale * (width * cos + glyphHeight * sin) / 2
    let halfHeight = scale * (glyphHeight * cos + width * sin) / 2
    return (halfWidth, halfHeight)
}

/// 词可见期间画出来的最宽尺寸：active（配置缩放 × activeScale，在 rotate 处）与
/// passed（配置缩放，从 rotate 转到 rotate + passedRotate，逐采样取最大）。宽高字号同一单位。
public func glowWordReach(width: CGFloat, fontSize: CGFloat, pose: GlowWordPose)
    -> (halfWidth: CGFloat, halfHeight: CGFloat) {
    let glyphHeight = fontSize * GlowWordOverlap.glyphHeightEm
    let active = reachAt(width: width, glyphHeight: glyphHeight,
                        scale: pose.scale * GlowWordOverlap.activeScale, rotateDeg: pose.rotate)
    var halfWidth = active.halfWidth
    var halfHeight = active.halfHeight
    let samples = GlowWordOverlap.passedTurnSamples
    for step in 0...samples {
        let angle = pose.rotate + pose.passedRotate * CGFloat(step) / CGFloat(samples)
        let passed = reachAt(width: width, glyphHeight: glyphHeight, scale: pose.scale, rotateDeg: angle)
        halfWidth = max(halfWidth, passed.halfWidth)
        halfHeight = max(halfHeight, passed.halfHeight)
    }
    return (halfWidth, halfHeight)
}

/// 相邻两词排版框之间刚好不相碰所需的间距：各朝对方伸出的距离 + 实际偏移量。
/// RTL 下第二个词在左侧。可能为负（留出负间距即可相清）。
public func glowWordPairGap(_ first: GlowWordPlacement, _ second: GlowWordPlacement,
                            fontSize: CGFloat, direction: LyricTextDirection) -> CGFloat {
    let firstReach = glowWordReach(width: first.width, fontSize: fontSize, pose: first.pose)
    let secondReach = glowWordReach(width: second.width, fontSize: fontSize, pose: second.pose)
    // x 正方向把画面向右推：LTR 朝向下一词，RTL 则是远离。
    let towardEachOther = direction == .rtl
        ? second.offset.x - first.offset.x
        : first.offset.x - second.offset.x
    return (firstReach.halfWidth - first.width / 2)
        + (secondReach.halfWidth - second.width / 2)
        + towardEachOther
}

/// 词伸出排版框四边的距离，按词自身 x/y 偏移把画面移离框中心。
public func glowWordOverflow(width: CGFloat, fontSize: CGFloat, pose: GlowWordPose,
                             offset: CGPoint = .zero) -> GlowWordOverflow {
    let reach = glowWordReach(width: width, fontSize: fontSize, pose: pose)
    let overWidth = reach.halfWidth - width / 2
    let overHeight = reach.halfHeight - (fontSize * GlowWordOverlap.lineHeightEm) / 2
    return GlowWordOverflow(
        left: max(0, overWidth - offset.x),
        right: max(0, overWidth + offset.x),
        top: max(0, overHeight - offset.y),
        bottom: max(0, overHeight + offset.y))
}
