import Foundation
import UIKit
import CoreText

// MARK: - 镜台词宽测量（对齐上游 dioramaTextRaster.ts measureDioramaText）
// 上游用 canvas 2D context.measureText（font: 700 128px 主题字体栈）；
// iOS 用 CoreText CTLineGetTypographicBounds 取排版推进宽度，分词后按前缀宽度定位。

/// 上游 DIORAMA_RASTER_FONT_PX（dioramaTextRaster.ts:22）。
public let dioramaRasterFontPx: CGFloat = 128

/// 上游 DEFAULT_FONT_WEIGHT（:23）：700；主题 fontWeight 覆盖时按上游 normalizeFontWeight 钳进 100..900。
private func resolvedFontWeight(_ theme: Theme) -> UIFont.Weight {
    let raw = min(900, max(100, theme.fontWeight ?? 700))
    return UIFont.Weight(CGFloat(raw) / 100)
}

/// 上游 BUILTIN_FONT_STACKS（fontStacks.ts:21-25）按 fontStyle 回落。
private func builtinFontFamilies(style: String) -> [String] {
    switch style {
    case "serif":
        return ["Iowan Old Style", "Noto Serif CJK SC", "Noto Serif JP", "Source Han Serif SC",
                "Songti SC", "STSong", "Georgia"]
    case "mono":
        return ["IBM Plex Mono", "Sarasa Mono SC", "Noto Sans Mono CJK SC", "Noto Sans Mono",
                "SFMono-Regular", "Consolas"]
    default:
        return ["Inter", "Noto Sans CJK SC", "Noto Sans JP", "Source Han Sans SC", "PingFang SC",
                "Hiragino Sans GB", "Microsoft YaHei", "Helvetica Neue", "Arial"]
    }
}

/// 上游 resolveThemeFontStack（fontStacks.ts:99-108）：自定义 fontFamily / fontFamilyStack 前置，去重后接内置栈。
public func dioramaThemeFontFamilies(_ theme: Theme) -> [String] {
    var custom: [String] = []
    if let ff = theme.fontFamily { custom.append(ff) }
    custom += theme.fontFamilyStack ?? []
    var seen = Set<String>()
    var stack: [String] = []
    for family in custom {
        let trimmed = family.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        let key = trimmed.lowercased()
        if seen.contains(key) { continue }
        seen.insert(key)
        stack.append(trimmed)
    }
    stack += builtinFontFamilies(style: theme.fontStyle)
    return stack
}

/// 主题字体栈内逐族尝试；全部回落系统字。
public func dioramaRasterFont(theme: Theme) -> UIFont {
    let weight = resolvedFontWeight(theme)
    for family in dioramaThemeFontFamilies(theme) {
        let traits: UIFontDescriptor.SymbolicTraits = weight >= .semibold ? .traitBold : []
        guard let descriptor = UIFontDescriptor(fontAttributes: [.family: family]).withSymbolicTraits(traits) else { continue }
        let font = UIFont(descriptor: descriptor, size: dioramaRasterFontPx)
        return font
    }
    return .systemFont(ofSize: dioramaRasterFontPx, weight: weight)
}

/// 无主题调用时的默认栅格字体（系统 128 bold）。
public func dioramaRasterFont(weight: UIFont.Weight = .bold) -> UIFont {
    .systemFont(ofSize: dioramaRasterFontPx, weight: weight)
}

/// 上游 measureDioramaText：测量给定文本在栅格字号下的推进宽度（px，含字距）。
public func dioramaMeasureTextWidth(_ text: String, font: UIFont? = nil) -> CGFloat {
    guard !text.isEmpty else { return 0 }
    let resolved = font ?? dioramaRasterFont()
    let attributes: [NSAttributedString.Key: Any] = [.font: resolved]
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attributed)
    let bounds = CTLineGetTypographicBounds(line, nil, nil, nil)
    return CGFloat(bounds)
}

/// 分词单元的排版结果（对应上游 PlacedUnitRaster 的栅格宽 / 高 / 前缀推进）。
public struct DioramaUnitMeasure: Equatable, Sendable {
    public var text: String
    public var prefixPx: CGFloat
    public var advancePx: CGFloat
    public var widthPx: CGFloat
    public var heightPx: CGFloat
    public init(text: String, prefixPx: CGFloat, advancePx: CGFloat,
                widthPx: CGFloat, heightPx: CGFloat) {
        self.text = text; self.prefixPx = prefixPx; self.advancePx = advancePx
        self.widthPx = widthPx; self.heightPx = heightPx
    }
}

/// 上游 layoutDioramaActiveUnits：整行总宽 + 每个单元的前缀推进（用于居中 / RTL 翻转定位）。
public func dioramaMeasureActiveUnits(fullText: String, units: [String],
                                      font: UIFont? = nil) -> (lineWidthPx: CGFloat, placed: [DioramaUnitMeasure]) {
    let resolved = font ?? dioramaRasterFont()
    let totalPx = dioramaMeasureTextWidth(fullText, font: resolved)
    var cursor = 0
    var placed: [DioramaUnitMeasure] = []
    for unit in units {
        let prefix = String(fullText.prefix(cursor))
        let prefixPx = dioramaMeasureTextWidth(prefix, font: resolved)
        let advancePx = dioramaMeasureTextWidth(unit, font: resolved)
        let heightPx = resolved.pointSize
        placed.append(DioramaUnitMeasure(
            text: unit, prefixPx: prefixPx, advancePx: advancePx,
            widthPx: advancePx, heightPx: heightPx))
        cursor += unit.unicodeScalars.count
    }
    return (totalPx, placed)
}

/// 栅格 px → 世界单位（上游 worldPerPx = LINE_FONT_SIZE / DIORAMA_RASTER_FONT_PX，dioramaSceneLayout.ts:203）。
public func dioramaWorldPerPx() -> Double {
    Double(dioramaLineFontSize) / Double(dioramaRasterFontPx)
}
