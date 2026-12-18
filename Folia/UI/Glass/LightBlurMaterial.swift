import SwiftUI
import UIKit

// MARK: - 低版本磨砂兜底（指南 §5.5）
// iOS 16–25 没有液态玻璃；用 UIBlurEffect 的 *Light* 固定浅色样式，避免自适应 Material
// 在深色模式下渲染成半透明黑。四档一一对应 iOS 26 的玻璃浓度。

/// 玻璃浓度档位：iOS 26 映射到 .clear / .regular；低版本映射到四档 MaterialLight。
public enum GlassTier: Sendable, Hashable {
    case ultraThin
    case thin
    case regular
    case thick
}

/// 白玻璃 / 黑玻璃。决定前景文字颜色是否随环境翻转（指南 §5.4）。
public enum GlassTone: Sendable, Hashable {
    case darkGlass   // 黑玻璃，浅色文字（深色沉浸默认）
    case lightGlass  // 白玻璃，深色文字
}

/// 低版本磨砂材质视图。
/// 红线（指南 §5.6）：UIBlurEffect 不暴露 style，不能廉价比较；updateUIView 直接重设 effect。
public struct LightBlurMaterial: UIViewRepresentable {
    public let tier: GlassTier
    public let veilOpacity: Double

    public init(tier: GlassTier, veilOpacity: Double = 0.12) {
        self.tier = tier
        self.veilOpacity = veilOpacity
    }

    private var blurStyle: UIBlurEffect.Style {
        switch tier {
        case .ultraThin: return .systemUltraThinMaterialLight
        case .thin: return .systemThinMaterialLight
        case .regular: return .systemMaterialLight
        case .thick: return .systemThickMaterialLight
        }
    }

    public func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: blurStyle))
        view.isUserInteractionEnabled = false   // 只是背景层，不挡点击
        view.backgroundColor = .clear
        return view
    }

    public func updateUIView(_ view: UIVisualEffectView, context: Context) {
        // 直接重设 effect，不比较 style（指南 §5.6 坑表第 6 条）
        view.effect = UIBlurEffect(style: blurStyle)
    }
}
