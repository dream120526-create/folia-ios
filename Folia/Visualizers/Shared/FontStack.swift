import Foundation
import UIKit

// MARK: - 字体栈（对齐上游 utils/fontStacks.ts resolveThemeFontStack / resolveThemeFontWeight）
// 主题自定义 fontFamily / fontFamilyStack 排在回退链最前，其后按 fontStyle 挂内置栈；
// iOS 逐个尝试 UIFont(name:)，不可用的族名跳过，最后落到系统对应族字体。

public enum FontStackResolver {

    /// 内置字体栈（对齐 BUILTIN_FONT_STACKS，去掉通用族关键字）。
    public static let builtinStacks: [String: [String]] = [
        "sans": ["Inter", "Noto Sans CJK SC", "Noto Sans JP", "Source Han Sans SC",
                 "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Helvetica Neue", "Arial"],
        "serif": ["獅尾四季春加糖SC", "Iowan Old Style", "Noto Serif CJK SC", "Noto Serif JP",
                  "Source Han Serif SC", "Songti SC", "STSong", "Georgia"],
        "mono": ["IBM Plex Mono", "Sarasa Mono SC", "Noto Sans Mono CJK SC", "Noto Sans Mono",
                 "SFMono-Regular", "Consolas"],
    ]

    private static let genericFamilies: Set<String> = [
        "serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui",
        "ui-serif", "ui-sans-serif", "ui-monospace", "ui-rounded", "emoji", "math", "fangsong",
    ]

    /// 主题解析后的字体族回退链（不含通用关键字）。
    public static func familyList(theme: Theme) -> [String] {
        var seen = Set<String>()
        var list: [String] = []
        let add = { (name: String?) in
            guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let cleaned = raw.replacingOccurrences(of: "^['\"]|['\"]$", with: "", options: .regularExpression)
            guard !cleaned.isEmpty else { return }
            let key = cleaned.lowercased()
            guard !seen.contains(key), !genericFamilies.contains(key) else { return }
            seen.insert(key)
            list.append(cleaned)
        }
        add(theme.fontFamily)
        theme.fontFamilyStack?.forEach { add($0) }
        let builtin = builtinStacks[theme.fontStyle] ?? builtinStacks["sans"] ?? []
        builtin.forEach { add($0) }
        return list
    }

    /// 主题权重（对齐 normalizeFontWeight：100–900，按 10 取整）。
    public static func weight(for theme: Theme, fallback: Int = 700) -> Int {
        guard let raw = theme.fontWeight else { return fallback }
        let clamped = Swift.min(900, Swift.max(100, raw))
        return Int(round(Double(clamped) / 10.0)) * 10
    }

    /// 按 fontStyle 取系统兜底字体。
    public static func systemFont(style: String, weight: UIFont.Weight, size: CGFloat) -> UIFont {
        switch style {
        case "serif":
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard let serifDescriptor = base.fontDescriptor.withDesign(.serif) else { return base }
            return UIFont(descriptor: serifDescriptor, size: size)
        case "mono":
            return .monospacedSystemFont(ofSize: size, weight: weight)
        default:
            return .systemFont(ofSize: size, weight: weight)
        }
    }

    /// 主题字体：自定义族在回退链中优先尝试，不可用即下一族，最终系统兜底。
    public static func font(theme: Theme, size: CGFloat, weight: Int? = nil) -> UIFont {
        let resolvedWeight = UIFont.Weight(rawValue: CGFloat(Double(weight ?? self.weight(for: theme)) / 1000.0))
        let base = systemFont(style: theme.fontStyle, weight: resolvedWeight, size: size)
        for family in familyList(theme: theme) {
            let descriptor = base.fontDescriptor.withFamily(family)
            let candidate = UIFont(descriptor: descriptor, size: size)
            // withFamily 对未知族名仍回退到系统族，以 familyName 是否保留来判定可用性。
            if candidate.familyName.caseInsensitiveCompare(family) == .orderedSame {
                return candidate
            }
        }
        return base
    }
}
