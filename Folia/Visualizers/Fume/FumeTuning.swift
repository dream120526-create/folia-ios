import Foundation

// MARK: - 浮名 fume 调参（对齐上游 types.ts DEFAULT_FUME_TUNING + tuning.ts 钳制范围）

public struct FumeTuning: Equatable, Sendable {
    public var hidePrintSymbols: Bool
    public var disableGeometricBackground: Bool
    public var backgroundObjectOpacity: Double
    public var textHoldRatio: Double
    public var cameraTrackingMode: String
    public var cameraSpeed: Double
    public var glowIntensity: Double
    public var heroScale: Double

    public static let `default` = FumeTuning(
        hidePrintSymbols: false,
        disableGeometricBackground: true,
        backgroundObjectOpacity: 0.5,
        textHoldRatio: 1,
        cameraTrackingMode: "smooth",
        cameraSpeed: 1,
        glowIntensity: 1,
        heroScale: 1)

    public init(hidePrintSymbols: Bool, disableGeometricBackground: Bool, backgroundObjectOpacity: Double,
                textHoldRatio: Double, cameraTrackingMode: String, cameraSpeed: Double,
                glowIntensity: Double, heroScale: Double) {
        self.hidePrintSymbols = hidePrintSymbols
        self.disableGeometricBackground = disableGeometricBackground
        self.backgroundObjectOpacity = backgroundObjectOpacity
        self.textHoldRatio = textHoldRatio
        self.cameraTrackingMode = cameraTrackingMode
        self.cameraSpeed = cameraSpeed
        self.glowIntensity = glowIntensity
        self.heroScale = heroScale
    }

    public static func resolve(_ patch: [String: JSONValue]?) -> FumeTuning {
        let base = Self.default
        guard let patch else { return base }
        let mode = patch["cameraTrackingMode"]?.stringValue
        return FumeTuning(
            hidePrintSymbols: patch["hidePrintSymbols"]?.boolValue ?? base.hidePrintSymbols,
            disableGeometricBackground: patch["disableGeometricBackground"]?.boolValue ?? base.disableGeometricBackground,
            backgroundObjectOpacity: clamp(patch["backgroundObjectOpacity"]?.doubleValue ?? base.backgroundObjectOpacity, 0, 1),
            textHoldRatio: clamp(patch["textHoldRatio"]?.doubleValue ?? base.textHoldRatio, 0, 1),
            cameraTrackingMode: (mode == "stepped" || mode == "smooth") ? mode! : base.cameraTrackingMode,
            cameraSpeed: clamp(patch["cameraSpeed"]?.doubleValue ?? base.cameraSpeed, 0.55, 1.85),
            glowIntensity: clamp(patch["glowIntensity"]?.doubleValue ?? base.glowIntensity, 0, 1.8),
            heroScale: clamp(patch["heroScale"]?.doubleValue ?? base.heroScale, 0.82, 1.32))
    }

    public var asJSON: [String: JSONValue] {
        [
            "hidePrintSymbols": .bool(hidePrintSymbols),
            "disableGeometricBackground": .bool(disableGeometricBackground),
            "backgroundObjectOpacity": .number(backgroundObjectOpacity),
            "textHoldRatio": .number(textHoldRatio),
            "cameraTrackingMode": .string(cameraTrackingMode),
            "cameraSpeed": .number(cameraSpeed),
            "glowIntensity": .number(glowIntensity),
            "heroScale": .number(heroScale),
        ]
    }
}
