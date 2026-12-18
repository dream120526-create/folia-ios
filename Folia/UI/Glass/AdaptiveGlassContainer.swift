import SwiftUI

// MARK: - 自适应玻璃容器（iOS 26 液态玻璃 / 低版本 LightBlurMaterial 同一判定）
// 红线（指南 §5）：
//  1. glassEffect 挂在有内容的视图本体上，不挂 Color.clear；外套不压 opacity。
//  2. 染色只用 tint；白玻璃配深字、黑玻璃配浅字，用 environment(\.colorScheme) 翻转。
//  3. Glass 类型不进公共属性签名；26 配置单独标 @available(iOS 26.0, *)。
//  4. 卡片与 listRowBackground 走同一个容器，保证一页内不出现黑卡白行。

public struct GlassContainer<Content: View>: View {
    private let tier: GlassTier
    private let tone: GlassTone
    private let tint: Color?
    private let cornerRadius: CGFloat
    private let veilOpacity: Double
    private let content: Content

    public init(tier: GlassTier = .thin,
                tone: GlassTone = .darkGlass,
                tint: Color? = nil,
                cornerRadius: CGFloat = 16,
                veilOpacity: Double = 0.12,
                @ViewBuilder content: () -> Content) {
        self.tier = tier
        self.tone = tone
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.veilOpacity = veilOpacity
        self.content = content()
    }

    @available(iOS 26.0, *)
    private var glassConfiguration: Glass {
        let base: Glass = (tier == .ultraThin || tier == .thin) ? .clear : .regular
        return base.tint(tint)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var borderColor: Color {
        tone == .lightGlass ? Color.black.opacity(0.10) : Color.white.opacity(0.16)
    }

    public var body: some View {
        if #available(iOS 26.0, *) {
            content
                // 环境翻转先于玻璃效果；白玻璃上子树取深色文字（指南 §5.4）
                .environment(\.colorScheme, tone == .lightGlass ? .light : .dark)
                .glassEffect(glassConfiguration, in: shape)
        } else {
            content
                .environment(\.colorScheme, tone == .lightGlass ? .light : .dark)
                .background(LightBlurMaterial(tier: tier))
                .overlay(Color.white.opacity(veilOpacity))
                .clipShape(shape)
                .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
        }
    }
}

/// 列表行背景：与卡片同一容器，避免一页内卡片黑、行白（指南 §5.6 坑表第 5 条）。
public struct GlassRowBackground<Content: View>: View {
    private let tier: GlassTier
    private let tone: GlassTone
    private let tint: Color?
    private let cornerRadius: CGFloat
    private let content: Content

    public init(tier: GlassTier = .thin,
                tone: GlassTone = .darkGlass,
                tint: Color? = nil,
                cornerRadius: CGFloat = 12,
                @ViewBuilder content: () -> Content) {
        self.tier = tier
        self.tone = tone
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        GlassContainer(tier: tier, tone: tone, tint: tint, cornerRadius: cornerRadius) {
            content
        }
    }
}

public extension View {
    /// 便捷玻璃包裹；卡片、底栏、面板统一入口。
    func foliaGlass(tier: GlassTier = .thin,
                    tone: GlassTone = .darkGlass,
                    tint: Color? = nil,
                    cornerRadius: CGFloat = 16) -> some View {
        GlassContainer(tier: tier, tone: tone, tint: tint,
                       cornerRadius: cornerRadius) { self }
    }
}
