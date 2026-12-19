import Foundation
import CoreGraphics
import UIKit

// MARK: - Lucide 图标链路（对齐上游 lucidePath2d.ts + modeGlyphs.tsx）
// 上游由 lucide-react 按需加载 SVG 路径；iOS 侧只打包实际用到的图标集，
// 路径数据取自 lucide-static 0.469.0；theme.lyricsIcons 按名解析，未命中回退 Star。

/// 一个图标：若干 SVG path + 若干圆（lucide 图标混用 path/circle 元素）。
public struct StageLucideIcon: Equatable, Sendable {
    public var paths: [String]
    public var circles: [(cx: CGFloat, cy: CGFloat, radius: CGFloat)]
    public init(paths: [String], circles: [(cx: CGFloat, cy: CGFloat, radius: CGFloat)] = []) {
        self.paths = paths; self.circles = circles
    }

    public static func == (lhs: StageLucideIcon, rhs: StageLucideIcon) -> Bool {
        guard lhs.paths == rhs.paths, lhs.circles.count == rhs.circles.count else { return false }
        for (a, b) in zip(lhs.circles, rhs.circles) {
            guard a.cx == b.cx, a.cy == b.cy, a.radius == b.radius else { return false }
        }
        return true
    }
}

public enum StageLucideResolver {
    /// 按上游名 / kebab 名解析；空名或未命中返回 Star 回退。
    public static func resolve(name: String?) -> StageLucideIcon {
        guard let raw = name?.lowercased().replacingOccurrences(of: " ", with: "-"),
              let icon = registry[raw] else { return starIcon }
        return icon
    }

    /// 生成适配到目标矩形的 CGPath（24×24 viewBox 等比映射）。
    public static func cgPath(_ icon: StageLucideIcon, in rect: CGRect) -> CGPath {
        let combined = CGMutablePath()
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        let transform = CGAffineTransform(scaleX: scaleX, y: scaleY)
        for d in icon.paths {
            let parser = SVGPathParser(d: d)
            parser.build()
            combined.addPath(parser.path, transform: transform)
        }
        for circle in icon.circles {
            let cx = rect.minX + circle.cx * scaleX
            let cy = rect.minY + circle.cy * scaleY
            let r = circle.radius * min(scaleX, scaleY)
            combined.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                            startAngle: 0, endAngle: .pi * 2, clockwise: false)
        }
        return combined
    }

    private static let starIcon = StageLucideIcon(paths: [
        "M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z",
    ])

    /// 实际打包的图标集（上游常见回退：Star / Flower / Heart / Moon / Sun / Music / Sparkles /
    /// CloudRain / Umbrella / Smile / Leaf / Store）。
    private static let registry: [String: StageLucideIcon] = [
        "star": starIcon,
        "flower": StageLucideIcon(paths: [
            "M12 16.5A4.5 4.5 0 1 1 7.5 12 4.5 4.5 0 1 1 12 7.5a4.5 4.5 0 1 1 4.5 4.5 4.5 4.5 0 1 1-4.5 4.5",
            "M12 7.5V9", "M7.5 12H9", "M16.5 12H15", "M12 16.5V15",
            "m8 8 1.88 1.88", "M14.12 9.88 16 8",
            "m8 16 1.88-1.88", "M14.12 14.12 16 16",
        ], circles: [(12, 12, 3)]),
        "heart": StageLucideIcon(paths: [
            "M19 14c1.49-1.46 3-3.21 3-5.5A5.5 5.5 0 0 0 16.5 3c-1.76 0-3 .5-4.5 2-1.5-1.5-2.74-2-4.5-2A5.5 5.5 0 0 0 2 8.5c0 2.3 1.5 4.05 3 5.5l7 7Z",
        ]),
        "moon": StageLucideIcon(paths: [
            "M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z",
        ]),
        "sun": StageLucideIcon(paths: [
            "M12 2v2", "M12 20v2", "m4.93 4.93 1.41 1.41", "m17.66 17.66 1.41 1.41",
            "M2 12h2", "M20 12h2", "m6.34 17.66-1.41 1.41", "m19.07 4.93-1.41 1.41",
        ], circles: [(12, 12, 4)]),
        "music": StageLucideIcon(paths: [
            "M9 18V5l12-2v13",
        ], circles: [(6, 18, 3), (18, 16, 3)]),
        "sparkles": StageLucideIcon(paths: [
            "M9.937 15.5A2 2 0 0 0 8.5 14.063l-6.135-1.582a.5.5 0 0 1 0-.962L8.5 9.936A2 2 0 0 0 9.937 8.5l1.582-6.135a.5.5 0 0 1 .963 0L14.063 8.5A2 2 0 0 0 15.5 9.937l6.135 1.581a.5.5 0 0 1 0 .964L15.5 14.063a2 2 0 0 0-1.437 1.437l-1.582 6.135a.5.5 0 0 1-.963 0z",
            "M20 3v4", "M22 5h-4", "M4 17v2", "M5 18H3",
        ]),
        "cloud-rain": StageLucideIcon(paths: [
            "M4 14.899A7 7 0 1 1 15.71 8h1.79a4.5 4.5 0 0 1 2.5 8.242",
            "M16 14v6", "M8 14v6", "M12 16v6",
        ]),
        "umbrella": StageLucideIcon(paths: [
            "M22 12a10.06 10.06 1 0 0-20 0Z", "M12 12v8a2 2 0 0 0 4 0", "M12 2v1",
        ]),
        "smile": StageLucideIcon(paths: [
            "M8 14s1.5 2 4 2 4-2 4-2",
        ], circles: [(12, 12, 10)]),
        "leaf": StageLucideIcon(paths: [
            "M11 20A7 7 0 0 1 9.8 6.1C15.5 5 17 4.48 19 2c1 2 2 4.18 2 8 0 5.5-4.78 10-10 10Z",
            "M2 21c0-3 1.85-5.36 5.08-6C9.5 14.52 12 13 13 12",
        ]),
        "store": StageLucideIcon(paths: [
            "m2 7 4.41-4.41A2 2 0 0 1 7.83 2h8.34a2 2 0 0 1 1.42.59L22 7",
            "M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8",
            "M15 22v-4a2 2 0 0 0-2-2h-2a2 2 0 0 0-2 2v4",
            "M2 7h20",
            "M22 7v3a2 2 0 0 1-2 2a2.7 2.7 0 0 1-1.59-.63.7.7 0 0 0-.82 0A2.7 2.7 0 0 1 16 12a2.7 2.7 0 0 1-1.59-.63.7.7 0 0 0-.82 0A2.7 2.7 0 0 1 12 12a2.7 2.7 0 0 1-1.59-.63.7.7 0 0 0-.82 0A2.7 2.7 0 0 1 8 12a2.7 2.7 0 0 1-1.59-.63.7.7 0 0 0-.82 0A2.7 2.7 0 0 1 4 12a2 2 0 0 1-2-2V7",
        ]),
    ]
}

// MARK: - 轻量 SVG path 解析（M/L/H/V/C/S/Q/A/Z，弧线采样为折线）

private final class SVGPathParser {
    let path: CGMutablePath
    private var current = CGPoint.zero
    private var start = CGPoint.zero
    private var prevCubic: CGPoint?
    private var prevQuad: CGPoint?
    private let tokens: [String]

    init(d: String) {
        path = CGMutablePath()
        tokens = SVGPathParser.tokenize(d)
    }

    private static let commandScalars: Set<UnicodeScalar> = [
        "M", "m", "L", "l", "H", "h", "V", "v",
        "C", "c", "S", "s", "Q", "q", "A", "a", "Z", "z",
    ]

    private static let commandCharacters: Set<Character> = [
        "M", "m", "L", "l", "H", "h", "V", "v",
        "C", "c", "S", "s", "Q", "q", "A", "a", "Z", "z",
    ]

    private static func isNumberScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar {
        case "0"..."9", ".", "-", "+", "e", "E": return true
        default: return false
        }
    }

    private static func tokenize(_ d: String) -> [String] {
        var out: [String] = []
        var number = ""
        for scalar in d.unicodeScalars {
            if isNumberScalar(scalar) {
                number.append(String(scalar))
            } else if commandScalars.contains(scalar) {
                if !number.isEmpty { out.append(number); number = "" }
                out.append(String(scalar))
            } else {
                if !number.isEmpty { out.append(number); number = "" }
            }
        }
        if !number.isEmpty { out.append(number) }
        return out
    }

    private func nextNumber(_ index: inout Int) -> CGFloat {
        guard index < tokens.count else { return 0 }
        let value = Double(tokens[index]) ?? 0
        index += 1
        return CGFloat(value)
    }

    func build() {
        var i = 0
        var command: Character = "M"
        while i < tokens.count {
            let token = tokens[i]
            if let first = token.first, SVGPathParser.commandCharacters.contains(first) {
                command = first
                i += 1
            }
            switch command {
            case "M", "m":
                var x = nextNumber(&i); var y = nextNumber(&i)
                if command == "m" { x += current.x; y += current.y }
                current = CGPoint(x: x, y: y); start = current
                path.move(to: current)
                command = command == "M" ? "L" : "l"
            case "L", "l":
                var x = nextNumber(&i); var y = nextNumber(&i)
                if command == "l" { x += current.x; y += current.y }
                current = CGPoint(x: x, y: y)
                path.addLine(to: current)
            case "H", "h":
                var x = nextNumber(&i)
                if command == "h" { x += current.x }
                current.x = x; path.addLine(to: current)
            case "V", "v":
                var y = nextNumber(&i)
                if command == "v" { y += current.y }
                current.y = y; path.addLine(to: current)
            case "C", "c":
                let x1 = nextNumber(&i), y1 = nextNumber(&i)
                let x2 = nextNumber(&i), y2 = nextNumber(&i)
                let x = nextNumber(&i), y = nextNumber(&i)
                let c1: CGPoint
                let c2: CGPoint
                if command == "c" {
                    c1 = CGPoint(x: current.x + x1, y: current.y + y1)
                    c2 = CGPoint(x: current.x + x2, y: current.y + y2)
                    current = CGPoint(x: current.x + x, y: current.y + y)
                } else {
                    c1 = CGPoint(x: x1, y: y1)
                    c2 = CGPoint(x: x2, y: y2)
                    current = CGPoint(x: x, y: y)
                }
                path.addCurve(to: current, control1: c1, control2: c2)
                prevCubic = c2
                prevQuad = nil
            case "S", "s":
                let x2 = nextNumber(&i), y2 = nextNumber(&i)
                let x = nextNumber(&i), y = nextNumber(&i)
                let c1 = prevCubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2: CGPoint
                if command == "s" {
                    c2 = CGPoint(x: current.x + x2, y: current.y + y2)
                    current = CGPoint(x: current.x + x, y: current.y + y)
                } else {
                    c2 = CGPoint(x: x2, y: y2)
                    current = CGPoint(x: x, y: y)
                }
                path.addCurve(to: current, control1: c1, control2: c2)
                prevCubic = c2
                prevQuad = nil
            case "Q", "q":
                let cx = nextNumber(&i), cy = nextNumber(&i)
                let x = nextNumber(&i), y = nextNumber(&i)
                let quad: CGPoint
                if command == "q" {
                    quad = CGPoint(x: current.x + cx, y: current.y + cy)
                    current = CGPoint(x: current.x + x, y: current.y + y)
                } else {
                    quad = CGPoint(x: cx, y: cy)
                    current = CGPoint(x: x, y: y)
                }
                prevQuad = quad
                path.addQuadCurve(to: current, control: quad)
                prevCubic = nil
            case "A", "a":
                let rx = nextNumber(&i), ry = nextNumber(&i)
                let phi = nextNumber(&i)
                let largeArc = nextNumber(&i) != 0
                let sweep = nextNumber(&i) != 0
                let x = nextNumber(&i), y = nextNumber(&i)
                let end = command == "a" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                addEllipticalArc(from: current, to: end, rx: rx, ry: ry,
                                 phi: phi, largeArc: largeArc, sweep: sweep)
                current = end
                prevCubic = nil; prevQuad = nil
            case "Z", "z":
                path.closeSubpath()
                current = start
            default:
                i += 1
            }
        }
    }

    private func addEllipticalArc(from p0: CGPoint, to p1: CGPoint, rx: CGFloat, ry: CGFloat,
                                  phi: CGFloat, largeArc: Bool, sweep: Bool) {
        guard rx > 0, ry > 0 else { path.addLine(to: p1); return }
        let phiR = phi * .pi / 180
        let cosP = Foundation.cos(phiR), sinP = Foundation.sin(phiR)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1p = cosP * dx + sinP * dy
        let y1p = -sinP * dx + cosP * dy
        let rx2 = rx * rx, ry2 = ry * ry
        let denom = rx2 * y1p * y1p + ry2 * x1p * x1p
        var lambda = rx2 * ry2 / max(denom, 1e-9)
        if lambda < 1 { lambda = 1 }
        let sqrtLambda = Foundation.sqrt(lambda)
        let coef: CGFloat = (largeArc != sweep) ? 1 : -1
        let cxp = coef * sqrtLambda * rx * y1p / ry
        let cyp = coef * sqrtLambda * ry * x1p / rx
        let cx = cosP * cxp - sinP * cyp + (p0.x + p1.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p0.y + p1.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = Foundation.sqrt(ux * ux + uy * uy) * Foundation.sqrt(vx * vx + vy * vy)
            var a = Foundation.acos(max(-1, min(1, dot / max(len, 1e-9))))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        let theta2 = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        var delta = theta2 - theta1
        if !sweep, delta > 0 { delta -= .pi * 2 }
        if sweep, delta < 0 { delta += .pi * 2 }

        let steps = 24
        for step in 1...steps {
            let t = theta1 + delta * CGFloat(step) / CGFloat(steps)
            let xp = rx * Foundation.cos(t), yp = ry * Foundation.sin(t)
            let x = cosP * xp - sinP * yp + cx
            let y = sinP * xp + cosP * yp + cy
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
}
