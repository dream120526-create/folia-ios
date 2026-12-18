import Foundation
import SwiftUI

// MARK: - 镜台 Diorama 调参（对齐上游 diorama/tuning.ts + types.ts DEFAULT_DIORAMA_TUNING）

/// 上游 DioramaGeometryVisibility（types.ts:1010-1024）。
public struct DioramaGeometryVisibility: Equatable, Sendable, Codable {
    public var enabled: Bool
    public var mode: String            // "clouds" | "corridor"
    public var strands: Bool
    public var blobs: Bool
    public var ribbons: Bool
    public var rings: Bool

    public init(enabled: Bool = true, mode: String = "clouds", strands: Bool = true,
                blobs: Bool = true, ribbons: Bool = true, rings: Bool = true) {
        self.enabled = enabled; self.mode = mode; self.strands = strands
        self.blobs = blobs; self.ribbons = ribbons; self.rings = rings
    }

    public static let `default` = DioramaGeometryVisibility()
}

/// 上游 DioramaTuning（types.ts:1060-1097）。
public struct DioramaTuning: Equatable, Sendable {
    public var cameraSpeed: Double
    public var motionAmount: Double
    public var audioReactivity: Double
    public var geometryVisibility: DioramaGeometryVisibility
    public var particleDensity: Int
    public var particleScale: Double
    public var particleGlowEnabled: Bool
    public var particleGlowIntensity: Double
    public var showParticles: Bool
    public var backgroundParticleCircumference: Int
    public var backgroundParticleRadial: Int
    public var glowEnabled: Bool
    public var glowIntensity: Double
    public var soulEnabled: Bool
    public var soulIntensity: Double
    public var soulActiveEnabled: Bool
    public var gradientEnabled: Bool
    public var gradientIntensity: Double
    public var keywordColoringEnabled: Bool

    public init(cameraSpeed: Double = 1, motionAmount: Double = 1, audioReactivity: Double = 1,
                geometryVisibility: DioramaGeometryVisibility = .default,
                particleDensity: Int = 576, particleScale: Double = 1,
                particleGlowEnabled: Bool = true, particleGlowIntensity: Double = 0.65,
                showParticles: Bool = true, backgroundParticleCircumference: Int = 28,
                backgroundParticleRadial: Int = 2, glowEnabled: Bool = true, glowIntensity: Double = 1,
                soulEnabled: Bool = true, soulIntensity: Double = 1, soulActiveEnabled: Bool = false,
                gradientEnabled: Bool = false, gradientIntensity: Double = 1,
                keywordColoringEnabled: Bool = true) {
        self.cameraSpeed = cameraSpeed; self.motionAmount = motionAmount
        self.audioReactivity = audioReactivity; self.geometryVisibility = geometryVisibility
        self.particleDensity = particleDensity; self.particleScale = particleScale
        self.particleGlowEnabled = particleGlowEnabled; self.particleGlowIntensity = particleGlowIntensity
        self.showParticles = showParticles; self.backgroundParticleCircumference = backgroundParticleCircumference
        self.backgroundParticleRadial = backgroundParticleRadial; self.glowEnabled = glowEnabled
        self.glowIntensity = glowIntensity; self.soulEnabled = soulEnabled; self.soulIntensity = soulIntensity
        self.soulActiveEnabled = soulActiveEnabled; self.gradientEnabled = gradientEnabled
        self.gradientIntensity = gradientIntensity; self.keywordColoringEnabled = keywordColoringEnabled
    }

    public static let `default` = DioramaTuning()
}

// 上游密度 / 尺寸 / 辉光区间常量（types.ts:1035-1058）。
public enum DioramaLimits {
    public static let particleDensityMin = 96
    public static let particleDensityMax = 1536
    public static let particleDensityStep = 24
    public static let moteCircumferenceMin = 4
    public static let moteCircumferenceMax = 48
    public static let moteCircumferenceStep = 2
    public static let moteRadialMin = 1
    public static let moteRadialMax = 4
    public static let moteRadialStep = 1
    public static let particleScaleMin = 0.65
    public static let particleScaleMax = 1.6
    public static let particleScaleStep = 0.05
    public static let particleGlowMin = 0.1
    public static let particleGlowMax = 1.5
    public static let particleGlowStep = 0.05
}

private enum Keys {
    static let cameraSpeed = "cameraSpeed"
    static let motionAmount = "motionAmount"
    static let audioReactivity = "audioReactivity"
    static let geometryVisibility = "geometryVisibility"
    static let particleDensity = "particleDensity"
    static let particleScale = "particleScale"
    static let particleGlowEnabled = "particleGlowEnabled"
    static let particleGlowIntensity = "particleGlowIntensity"
    static let showParticles = "showParticles"
    static let backgroundParticleCircumference = "backgroundParticleCircumference"
    static let backgroundParticleRadial = "backgroundParticleRadial"
    static let glowEnabled = "glowEnabled"
    static let glowIntensity = "glowIntensity"
    static let soulEnabled = "soulEnabled"
    static let soulIntensity = "soulIntensity"
    static let soulActiveEnabled = "soulActiveEnabled"
    static let gradientEnabled = "gradientEnabled"
    static let gradientIntensity = "gradientIntensity"
    static let keywordColoringEnabled = "keywordColoringEnabled"
}

public enum DioramaTuningResolver {
    /// 上游 resolveStoredDioramaTuning（tuning.ts:15-60）：缺省取默认，数字钳进区间。
    public static func resolve(_ tuning: [String: JSONValue]?) -> DioramaTuning {
        let base = DioramaTuning.default
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
            guard v.isFinite else { return fallback }
            return min(hi, max(lo, v))
        }
        func clampInt(_ v: Double, _ lo: Int, _ hi: Int, _ fallback: Int) -> Int {
            Int(clamp(v, Double(lo), Double(hi), Double(fallback)).rounded())
        }

        let geo: DioramaGeometryVisibility
        if let geoJSON = tuning?[Keys.geometryVisibility], case .object(let dict) = geoJSON {
            geo = DioramaGeometryVisibility(
                enabled: dict["enabled"]?.boolValue ?? base.geometryVisibility.enabled,
                mode: dict["mode"]?.stringValue ?? base.geometryVisibility.mode,
                strands: dict["strands"]?.boolValue ?? base.geometryVisibility.strands,
                blobs: dict["blobs"]?.boolValue ?? base.geometryVisibility.blobs,
                ribbons: dict["ribbons"]?.boolValue ?? base.geometryVisibility.ribbons,
                rings: dict["rings"]?.boolValue ?? base.geometryVisibility.rings)
        } else {
            geo = base.geometryVisibility
        }

        return DioramaTuning(
            cameraSpeed: clamp(tuning?[Keys.cameraSpeed]?.doubleValue ?? base.cameraSpeed, 0.55, 1.85, base.cameraSpeed),
            motionAmount: clamp(tuning?[Keys.motionAmount]?.doubleValue ?? base.motionAmount, 0.4, 1.6, base.motionAmount),
            audioReactivity: clamp(tuning?[Keys.audioReactivity]?.doubleValue ?? base.audioReactivity, 0, 1.5, base.audioReactivity),
            geometryVisibility: geo,
            particleDensity: clampInt(tuning?[Keys.particleDensity]?.doubleValue ?? Double(base.particleDensity),
                                      DioramaLimits.particleDensityMin, DioramaLimits.particleDensityMax, base.particleDensity),
            particleScale: clamp(tuning?[Keys.particleScale]?.doubleValue ?? base.particleScale,
                                 DioramaLimits.particleScaleMin, DioramaLimits.particleScaleMax, base.particleScale),
            particleGlowEnabled: tuning?[Keys.particleGlowEnabled]?.boolValue ?? base.particleGlowEnabled,
            particleGlowIntensity: clamp(tuning?[Keys.particleGlowIntensity]?.doubleValue ?? base.particleGlowIntensity,
                                         DioramaLimits.particleGlowMin, DioramaLimits.particleGlowMax, base.particleGlowIntensity),
            showParticles: tuning?[Keys.showParticles]?.boolValue ?? base.showParticles,
            backgroundParticleCircumference: clampInt(
                tuning?[Keys.backgroundParticleCircumference]?.doubleValue ?? Double(base.backgroundParticleCircumference),
                DioramaLimits.moteCircumferenceMin, DioramaLimits.moteCircumferenceMax, base.backgroundParticleCircumference),
            backgroundParticleRadial: clampInt(
                tuning?[Keys.backgroundParticleRadial]?.doubleValue ?? Double(base.backgroundParticleRadial),
                DioramaLimits.moteRadialMin, DioramaLimits.moteRadialMax, base.backgroundParticleRadial),
            glowEnabled: tuning?[Keys.glowEnabled]?.boolValue ?? base.glowEnabled,
            glowIntensity: clamp(tuning?[Keys.glowIntensity]?.doubleValue ?? base.glowIntensity, 0.1, 1.5, base.glowIntensity),
            soulEnabled: tuning?[Keys.soulEnabled]?.boolValue ?? base.soulEnabled,
            soulIntensity: clamp(tuning?[Keys.soulIntensity]?.doubleValue ?? base.soulIntensity, 0.1, 1.5, base.soulIntensity),
            soulActiveEnabled: tuning?[Keys.soulActiveEnabled]?.boolValue ?? base.soulActiveEnabled,
            gradientEnabled: tuning?[Keys.gradientEnabled]?.boolValue ?? base.gradientEnabled,
            gradientIntensity: clamp(tuning?[Keys.gradientIntensity]?.doubleValue ?? base.gradientIntensity, 0.1, 1.5, base.gradientIntensity),
            keywordColoringEnabled: tuning?[Keys.keywordColoringEnabled]?.boolValue ?? base.keywordColoringEnabled)
    }

    public static func dictionary(_ tuning: DioramaTuning) -> [String: JSONValue] {
        let geo: [String: JSONValue] = [
            "enabled": .bool(tuning.geometryVisibility.enabled),
            "mode": .string(tuning.geometryVisibility.mode),
            "strands": .bool(tuning.geometryVisibility.strands),
            "blobs": .bool(tuning.geometryVisibility.blobs),
            "ribbons": .bool(tuning.geometryVisibility.ribbons),
            "rings": .bool(tuning.geometryVisibility.rings),
        ]
        return [
            Keys.cameraSpeed: .number(tuning.cameraSpeed),
            Keys.motionAmount: .number(tuning.motionAmount),
            Keys.audioReactivity: .number(tuning.audioReactivity),
            Keys.geometryVisibility: .object(geo),
            Keys.particleDensity: .number(Double(tuning.particleDensity)),
            Keys.particleScale: .number(tuning.particleScale),
            Keys.particleGlowEnabled: .bool(tuning.particleGlowEnabled),
            Keys.particleGlowIntensity: .number(tuning.particleGlowIntensity),
            Keys.showParticles: .bool(tuning.showParticles),
            Keys.backgroundParticleCircumference: .number(Double(tuning.backgroundParticleCircumference)),
            Keys.backgroundParticleRadial: .number(Double(tuning.backgroundParticleRadial)),
            Keys.glowEnabled: .bool(tuning.glowEnabled),
            Keys.glowIntensity: .number(tuning.glowIntensity),
            Keys.soulEnabled: .bool(tuning.soulEnabled),
            Keys.soulIntensity: .number(tuning.soulIntensity),
            Keys.soulActiveEnabled: .bool(tuning.soulActiveEnabled),
            Keys.gradientEnabled: .bool(tuning.gradientEnabled),
            Keys.gradientIntensity: .number(tuning.gradientIntensity),
            Keys.keywordColoringEnabled: .bool(tuning.keywordColoringEnabled),
        ]
    }
}
