import Foundation
import UIKit
import CoreGraphics

// MARK: - 共享文字绘制（发光字 / 阴影 / 变换），三套动画共用

public enum WordPainter {

    /// 主题 → UIFont（对齐 resolveThemeFontStack / resolveThemeFontWeight，缺省 700）
    public static func font(theme: Theme, size: CGFloat, weight: Int? = nil) -> UIFont {
        FontStackResolver.font(theme: theme, size: size, weight: weight)
    }

    /// 测量文本宽度（CoreText/NSAttributedString 实测，对齐 measureGlowWordWidth，不做近似）
    public static func measure(_ text: String, font: UIFont) -> CGFloat {
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        return attr.size().width
    }

    /// 绘制一个词：中心在 (cx, cy)，按 scale / rotation / 透明度 / 发光绘制。
    public static func drawWord(in ctx: CGContext,
                                text: String,
                                font: UIFont,
                                center: CGPoint,
                                scale: CGFloat,
                                rotationDeg: CGFloat,
                                bodyAlpha: Double,
                                color: String,
                                glowColor: String,
                                glowIntensity: Double,
                                glowRadius: (inner: Double, outer: Double),
                                blur: Double) {
        guard bodyAlpha > 0.004, !text.isEmpty else { return }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotationDeg * .pi / 180)
        ctx.scaleBy(x: scale, y: scale)

        let attr: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(css: color).withAlphaComponent(CGFloat(bodyAlpha)),
        ]
        let size = NSAttributedString(string: text, attributes: attr).size()
        let origin = CGPoint(x: -size.width / 2, y: -size.height / 2)

        // 发光层：双环阴影（对齐 textShadowAt inner/outer）
        let glow = clamp(glowIntensity, 0, 1.6)
        if glow > 0.01 {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(css: glowColor).withAlphaComponent(CGFloat(min(0.98, glow)))
            shadow.shadowBlurRadius = CGFloat(glowRadius.outer)
            ctx.setShadow(offset: .zero, blur: shadow.shadowBlurRadius,
                          color: (shadow.shadowColor as? UIColor)?.cgColor)
            let text = NSAttributedString(string: text, attributes: attr)
            text.draw(at: origin)
            // 内环
            let innerShadow = NSShadow()
            innerShadow.shadowColor = UIColor(css: glowColor).withAlphaComponent(CGFloat(min(0.92, glow * 0.92)))
            innerShadow.shadowBlurRadius = CGFloat(glowRadius.inner)
            ctx.setShadow(offset: .zero, blur: innerShadow.shadowBlurRadius,
                          color: (innerShadow.shadowColor as? UIColor)?.cgColor)
            text.draw(at: origin)
        } else {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            NSAttributedString(string: text, attributes: attr).draw(at: origin)
        }
        ctx.restoreGState()
    }

    /// 合唱涟漪环（对齐 GlowWord chorus ripple：150% 方形、0.5s easeOut 扩环）
    public static func drawChorusRipple(in ctx: CGContext, center: CGPoint, radius: CGFloat,
                                        color: String, alpha: Double, lineWidth: CGFloat = 1.2) {
        guard alpha > 0.01 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(UIColor(css: color).withAlphaComponent(CGFloat(alpha)).cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.beginPath()
        ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
