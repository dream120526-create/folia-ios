import Foundation
import CoreGraphics
import UIKit

// MARK: - 封面取色：OKLab 空间 k-means 调色
//
// 对齐上游 src/utils/colorExtractor.ts + coverPaletteAnalysis.ts：
// 采样封面像素 → OKLab 均匀色空间聚类 → 按人群/亮度/饱和度挑背景、主色、强调色、次要色。

/// 双端主题（light / dark）
struct DualTheme: Equatable, Sendable {
    var light: Theme
    var dark: Theme
}

struct LabColor: Equatable, Sendable {
    var l: Double
    var a: Double
    var b: Double
    var r: Double
    var g: Double
    var bBlue: Double
    var population: Double
}

enum ColorPalette {
    static let kMeansClusters = 5
    static let kMeansRounds = 8

    // MARK: - 提取主色

    static func extract(from image: UIImage, clusterCount: Int = kMeansClusters) -> [LabColor] {
        guard let cg = image.cgImage else { return [] }
        let width = 32
        let height = 32
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var samples: [[Double]] = []
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let r = Double(pixels[i]) / 255.0
                let g = Double(pixels[i + 1]) / 255.0
                let b = Double(pixels[i + 2]) / 255.0
                samples.append(okLab(r: r, g: g, b: b))
            }
        }

        let centroids = kMeans(samples: samples, k: clusterCount)
        return centroids.sorted { $0.population > $1.population }
    }

    // MARK: - k-means

    private static func kMeans(samples: [[Double]], k: Int) -> [LabColor] {
        guard !samples.isEmpty else { return [] }
        let dim = 3
        // 初始质心：均匀取样本
        var centers: [[Double]] = []
        let step = max(1, samples.count / k)
        for i in 0..<k {
            let idx = min(i * step, samples.count - 1)
            centers.append(samples[idx])
        }
        var membership = [Int](repeating: -1, count: samples.count)

        for _ in 0..<kMeansRounds {
            for (idx, sample) in samples.enumerated() {
                var best = 0
                var bestDist = Double.infinity
                for (cIdx, center) in centers.enumerated() {
                    let d = distance(sample, center)
                    if d < bestDist { bestDist = d; best = cIdx }
                }
                membership[idx] = best
            }
            for cIdx in 0..<k {
                let members = samples.enumerated().filter { membership[$0.offset] == cIdx }
                guard !members.isEmpty else { continue }
                var mean = [Double](repeating: 0, count: dim)
                for (_, s) in members {
                    for d in 0..<dim { mean[d] += s[d] }
                }
                for d in 0..<dim { mean[d] /= Double(members.count) }
                centers[cIdx] = mean
            }
        }

        var result: [LabColor] = []
        for cIdx in 0..<k {
            let members = samples.enumerated().filter { membership[$0.offset] == cIdx }
            guard !members.isEmpty else { continue }
            let center = centers[cIdx]
            let rgb = oklabToRgb(center)
            result.append(LabColor(
                l: center[0], a: center[1], b: center[2],
                r: rgb.r, g: rgb.g, bBlue: rgb.b,
                population: Double(members.count) / Double(samples.count)))
        }
        return result
    }

    private static func distance(_ x: [Double], _ y: [Double]) -> Double {
        zip(x, y).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)
    }

    // MARK: - sRGB ↔ OKLab

    private static func linearize(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func okLab(r: Double, g: Double, b: Double) -> [Double] {
        let lr = linearize(r), lg = linearize(g), lb = linearize(b)
        let l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
        let m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
        let s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb
        let lc = cbrt(l), mc = cbrt(m), sc = cbrt(s)
        let L = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
        let A = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
        let B = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757933 * sc
        return [L, A, B]
    }

    private static func oklabToRgb(_ lab: [Double]) -> (r: Double, g: Double, b: Double) {
        let L = lab[0], A = lab[1], B = lab[2]
        let lc = L + 0.3963377774 * A + 0.2158037573 * B
        let mc = L - 0.1055613458 * A - 0.0638541728 * B
        let sc = L - 0.0894841775 * A - 1.2914855480 * B
        let l = lc * lc * lc, m = mc * mc * mc, s = sc * sc * sc
        let lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return (gamma(lr), gamma(lg), gamma(lb))
    }

    private static func gamma(_ c: Double) -> Double {
        let clamped = min(1, max(0, c))
        return clamped <= 0.0031308 ? clamped * 12.92 : pow(clamped, 1 / 2.4) * 1.055 - 0.055
    }

    // MARK: - 主题生成

    /// 从封面主色构建双端主题（无 AI 时的兜底，对齐上游 generateBuiltinDualTheme）
    static func theme(from colors: [LabColor], name: String) -> DualTheme {
        guard !colors.isEmpty else {
            return DualTheme(
                light: Theme(name: name, backgroundColor: "#F2EFE9", primaryColor: "#1C1C22",
                             accentColor: "#7A6FD6", secondaryColor: "#55555E"),
                dark: Theme(name: name, backgroundColor: "#0B0B10", primaryColor: "#FFFFFF",
                            accentColor: "#8B7CF6", secondaryColor: "#A0A0B8"))
        }
        let sortedByLuminance = colors.sorted { $0.l > $1.l }
        let darkBg = sortedByLuminance.last ?? colors[0]
        let lightBg = sortedByLuminance.first ?? colors[0]
        let accent = colors.max(by: { chroma($0) < chroma($1) }) ?? colors[0]
        let secondary = colors[min(1, colors.count - 1)]

        let darkTheme = Theme(
            name: name,
            backgroundColor: hex(darkBg.r, darkBg.g, darkBg.bBlue),
            primaryColor: "#FFFFFF",
            accentColor: hex(accent.r, accent.g, accent.bBlue),
            secondaryColor: hex(secondary.r, secondary.g, secondary.bBlue))
        let lightTheme = Theme(
            name: name,
            backgroundColor: hex(lightBg.r, lightBg.g, lightBg.bBlue),
            primaryColor: "#1C1C22",
            accentColor: hex(accent.r, accent.g, accent.bBlue),
            secondaryColor: hex(secondary.r, secondary.g, secondary.bBlue))
        return DualTheme(light: lightTheme, dark: darkTheme)
    }

    private static func chroma(_ c: LabColor) -> Double {
        sqrt(c.a * c.a + c.b * c.b)
    }

    private static func hex(_ r: Double, _ g: Double, _ b: Double) -> String {
        let ri = Int(round(min(1, max(0, r)) * 255))
        let gi = Int(round(min(1, max(0, g)) * 255))
        let bi = Int(round(min(1, max(0, b)) * 255))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}
