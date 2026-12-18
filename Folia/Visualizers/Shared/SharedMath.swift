import Foundation
import CoreGraphics
import SwiftUI
import UIKit

// MARK: - 共享数值 / 缓动 / 字形 / 种子（对齐上游 visualizer/* 与 fume/fumeMath.ts）
// 纯函数集合，歌词解析器与三套动画共用。

/// 数值夹取（对齐 fumeMath.ts:16 clamp）
@inlinable public func clamp(_ value: Double, _ min: Double, _ max: Double) -> Double {
    Swift.min(Swift.max(value, min), max)
}

/// 线性插值（对齐 fumeMath.ts:17 mix）
@inlinable public func mix(_ from: Double, _ to: Double, _ amount: Double) -> Double {
    from + (to - from) * amount
}

/// 二次贝塞尔（对齐 fumeMath.ts:18 quadraticBezier）
public func quadraticBezier(_ from: Double, _ control: Double, _ to: Double, _ amount: Double) -> Double {
    let t = clamp(amount, 0, 1)
    let inv = 1 - t
    return inv * inv * from + 2 * inv * t * control + t * t * to
}

public func easeOutCubic(_ value: Double) -> Double {
    1 - pow(1 - clamp(value, 0, 1), 3)
}

public func easeInCubic(_ value: Double) -> Double {
    pow(clamp(value, 0, 1), 3)
}

public func easeInOutCubic(_ value: Double) -> Double {
    let n = clamp(value, 0, 1)
    if n < 0.5 { return 4 * n * n * n }
    return 1 - pow(-2 * n + 2, 3) / 2
}

public func easeInOutQuad(_ value: Double) -> Double {
    let n = clamp(value, 0, 1)
    return n < 0.5 ? 2 * n * n : 1 - pow(-2 * n + 2, 2) / 2
}

/// 延迟峰值包络（对齐 fumeMath.ts:31 resolveDelayedGlowEnvelope）
public func resolveDelayedGlowEnvelope(_ progress: Double, peakProgress: Double = 0.8) -> Double {
    let normalized = clamp(progress, 0, 1)
    let clampedPeak = clamp(peakProgress, 0.05, 0.95)
    if normalized <= clampedPeak {
        return easeOutCubic(normalized / clampedPeak)
    }
    return 1 - easeInCubic((normalized - clampedPeak) / (1 - clampedPeak))
}

/// CJK 判定（对齐 fumeMath.ts:45 / cadenzaEnvelopes.ts:33）
public func isCJKText(_ text: String) -> Bool {
    let cjk = try? NSRegularExpression(pattern: "[\\u{4e00}-\\u{9fa5}\\u{3040}-\\u{30ff}\\u{ac00}-\\u{d7af}]")
    let range = NSRange(text.startIndex..., in: text)
    return cjk?.firstMatch(in: text, range: range) != nil
}

/// 按 UTF-16 单元之外的字形簇切分（对齐 graphemeTiming.ts splitLyricGraphemes / Intl.Segmenter grapheme）
public func splitLyricGraphemes(_ text: String) -> [String] {
    if text.isEmpty { return [] }
    let chars = Array(text)
    var graphemes: [String] = []
    var idx = 0
    let scalars = Array(text.unicodeScalars)
    // 先按 unicodeScalar 边界拆分，再把组合标记合并到前一字符
    var current = ""
    for scalar in scalars {
        let scalarCategory = scalar.properties.generalCategory
        let isCombiningMark = scalarCategory == .nonspacingMark
            || scalarCategory == .spacingCombiningMark
            || scalarCategory == .enclosingMark
        if isCombiningMark && !current.isEmpty {
            current.append(String(scalar))
        } else {
            if !current.isEmpty { graphemes.append(current) }
            current = String(scalar)
        }
    }
    if !current.isEmpty { graphemes.append(current) }
    // 兜底：若分段结果与字符数一致则直接返回字符
    return graphemes.isEmpty ? chars.map { String($0) } : graphemes
}

// MARK: - FNV-1a 字符串哈希（对齐 fumeMath.ts:47 hashString / visualizerSeedHash.ts）

/// 32 位 FNV-1a（对齐 Math.imul(hash, 16777619)）
public func hashString32(_ input: String) -> UInt32 {
    var hash: UInt32 = 2166136261
    for scalar in input.unicodeScalars {
        hash ^= UInt32(scalar.value)
        hash = hash &* 16777619
    }
    return hash
}

/// 确定性 0..1 种子（对齐 fumeMath.ts:56 seeded）
public func seeded01(_ seed: String) -> Double {
    Double(hashString32(seed) % 10_000) / 10_000
}

/// Mulberry32 确定性 PRNG（对齐 visualizerSeedHash.ts 的种子随机）
public func mulberry32(_ seed: UInt32) -> () -> Double {
    var a = seed
    return {
        a &+= 0x6D2B79F5
        var t = a
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t + (t ^ (t >> 7)) &* (t | 61)
        // UInt32 为无符号整数，>> 即逻辑右移，与 JS >>> 0 语义等价；Swift 无 >>> 运算符
        return Double((t ^ (t >> 14)) >> 0) / 4294967296.0
    }
}

// MARK: - 颜色工具（对齐 utils/colorMix.ts colorWithAlpha / mixColors）

extension Color {
    /// 解析 CSS 颜色串为 RGBA 分量；失败返回白色。
    public static func rgba(from css: String) -> (r: Double, g: Double, b: Double, a: Double) {
        var s = css.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("#") {
            s.removeFirst()
            if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
            if s.count == 6 { s += "ff" }
            if s.count == 8, let v = UInt32(s, radix: 16) {
                return (Double((v >> 24) & 0xFF) / 255,
                        Double((v >> 16) & 0xFF) / 255,
                        Double((v >> 8) & 0xFF) / 255,
                        Double(v & 0xFF) / 255)
            }
        } else if s.hasPrefix("rgb") {
            let nums = s.components(separatedBy: CharacterSet(charactersIn: "rgba(),% "))
                .compactMap { Double($0) }
            if nums.count >= 3 {
                return (nums[0] / 255, nums[1] / 255, nums[2] / 255, nums.count > 3 ? nums[3] : 1)
            }
        }
        return (1, 1, 1, 1)
    }

    /// 带透明度的 CSS 串（对齐 colorWithAlpha）
    public static func colorWithAlpha(_ css: String, _ alpha: Double) -> String {
        let c = rgba(from: css)
        let a = clamp(alpha, 0, 1)
        return String(format: "rgba(%.3f, %.3f, %.3f, %.3f)", c.r, c.g, c.b, a)
    }

    /// 两色按比例混合（对齐 mixColors）
    public static func mixColors(_ a: String, _ b: String, _ t: Double) -> String {
        let ca = rgba(from: a), cb = rgba(from: b)
        let k = clamp(t, 0, 1)
        return String(format: "rgba(%.3f, %.3f, %.3f, %.3f)",
                      Folia.mix(ca.r, cb.r, k), Folia.mix(ca.g, cb.g, k),
                      Folia.mix(ca.b, cb.b, k), Folia.mix(ca.a, cb.a, k))
    }
}

public extension UIColor {
    /// CSS 颜色串 → UIColor（对齐 Core Color(css:) 解析规则）
    convenience init(css: String) {
        let c = Color.rgba(from: css)
        self.init(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
    }
}
