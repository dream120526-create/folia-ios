import Foundation
import CoreGraphics

// MARK: - 视频背景层帧变换数学（对齐上游 videoLayer/VideoLayer.tsx 定位与手动调整）
// 不自动裁切：先给 aspectFill 基准铺满（不出上下大黑边），再叠加手动平移 / 缩放 / 旋转。

public struct StageVideoLayerGeometry: Equatable, Sendable {
    /// aspectFill 基准缩放（视频原始尺寸 → 视口铺满）。
    public static func aspectFillScale(video: CGSize, view: CGSize) -> Double {
        guard video.width > 0, video.height > 0, view.width > 0, view.height > 0 else { return 1 }
        return max(Double(view.width / video.width), Double(view.height / video.height))
    }

    /// 手动平移归一化：px → [-1, 1]（中心为 0）。
    public static func normalizeCenter(centerPx: CGPoint, view: CGSize) -> (centerX: Double, centerY: Double) {
        guard view.width > 0, view.height > 0 else { return (0, 0) }
        return (Double(centerPx.x / (view.width / 2)), Double(centerPx.y / (view.height / 2)))
    }

    /// 归一化中心 → px。
    public static func centerPixels(centerX: Double, centerY: Double, view: CGSize) -> CGPoint {
        CGPoint(x: centerX * Double(view.width / 2), y: centerY * Double(view.height / 2))
    }

    /// 合成基准变换：aspectFill 铺满 → 手动缩放 → 旋转 → 平移到中心。
    public static func baseTransform(frame: VideoLayerFrame, video: CGSize, view: CGSize) -> CGAffineTransform {
        let fill = aspectFillScale(video: video, view: view)
        let scale = fill * frame.scale
        let center = centerPixels(centerX: frame.centerX, centerY: frame.centerY, view: view)
        return CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: CGFloat(frame.rotation))
            .scaledBy(x: CGFloat(scale), y: CGFloat(scale))
    }

    /// 手势增量累加：平移 px → 归一化；缩放乘性；旋转累加。
    public static func applyPan(previous: VideoLayerFrame, translationPx: CGPoint, view: CGSize) -> VideoLayerFrame {
        let center = centerPixels(centerX: previous.centerX, centerY: previous.centerY, view: view)
        let next = normalizeCenter(centerPx: CGPoint(x: center.x + translationPx.x, y: center.y + translationPx.y), view: view)
        var copy = previous
        copy.centerX = next.centerX
        copy.centerY = next.centerY
        return copy
    }

    public static func applyPinch(previous: VideoLayerFrame, factor: Double) -> VideoLayerFrame {
        var copy = previous
        copy.scale = max(0.2, previous.scale * factor)
        return copy
    }

    public static func applyRotation(previous: VideoLayerFrame, deltaRadians: Double) -> VideoLayerFrame {
        var copy = previous
        copy.rotation = previous.rotation + deltaRadians
        return copy
    }
}
