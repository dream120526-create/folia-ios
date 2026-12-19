import Foundation
import CoreGraphics

// MARK: - 样式转场（对齐上游 styleTransition/softFocus.ts + layerTransition.ts）
// 旧样式向前飘出、模糊消失；新样式从同一处模糊中落定。两层都保持不小于满幅，不出边缘。

/// 上游 softFocus 关键帧（softFocus.ts:6-18）。
public struct StageLayerTransition: Equatable, Sendable {
    public var leaveOpacity: Double
    public var leaveBlurPx: Double
    public var leaveScale: Double
    public var leaveDuration: Double
    public var leaveDelay: Double
    public var enterOpacity: Double
    public var enterBlurPx: Double
    public var enterScale: Double
    public var enterDelay: Double
    public var enterDuration: Double

    public init(leaveOpacity: Double = 0, leaveBlurPx: Double = 8, leaveScale: Double = 1.02,
                leaveDuration: Double = 0.36, leaveDelay: Double = 0,
                enterOpacity: Double = 0, enterBlurPx: Double = 8, enterScale: Double = 1.02,
                enterDelay: Double = 0.08, enterDuration: Double = 0.52) {
        self.leaveOpacity = leaveOpacity; self.leaveBlurPx = leaveBlurPx; self.leaveScale = leaveScale
        self.leaveDuration = leaveDuration; self.leaveDelay = leaveDelay
        self.enterOpacity = enterOpacity; self.enterBlurPx = enterBlurPx; self.enterScale = enterScale
        self.enterDelay = enterDelay; self.enterDuration = enterDuration
    }

    public static let softFocus = StageLayerTransition()
}

/// 上游 ShownLayer（layerTransition.ts:80-87）。
public struct StageShownLayer<T: Equatable>: Equatable, Sendable {
    public var key: Int
    public var value: T
    public var leaving: Bool
    public var comesIn: Bool
    public var waits: Bool
    public init(key: Int, value: T, leaving: Bool, comesIn: Bool, waits: Bool) {
        self.key = key; self.value = value; self.leaving = leaving
        self.comesIn = comesIn; self.waits = waits
    }
}

private func started<T>(_ layers: [StageShownLayer<T>]) -> [StageShownLayer<T>] {
    layers.map { StageShownLayer(key: $0.key, value: $0.value, leaving: $0.leaving,
                                 comesIn: $0.comesIn, waits: false) }
}

/// 上游 nextShownLayers（layerTransition.ts:103-127）：最多挂两层；新层压在离开层之上。
public func nextStageShownLayers<T: Equatable>(
    layers: [StageShownLayer<T>], value: T, animate: Bool, waits: Bool
) -> [StageShownLayer<T>] {
    guard let top = layers.last else {
        return [StageShownLayer(key: 0, value: value, leaving: false, comesIn: false, waits: false)]
    }
    let below = top.leaving && layers.count > 1 ? Array(layers.dropLast()) : layers
    let current = below[below.count - 1]

    if current.value == value {
        if !animate {
            return layers.count == 1 && !current.waits ? layers : [StageShownLayer(
                key: current.key, value: current.value, leaving: current.leaving,
                comesIn: current.comesIn, waits: false)]
        }
        return current.waits && !waits ? started(layers) : layers
    }

    let next = StageShownLayer<T>(key: top.key + 1, value: value, leaving: false,
                                  comesIn: animate, waits: animate && waits)
    if !animate { return [next] }

    let onScreen = below.count > 1 ? below[below.count - 2] : nil
    if !current.waits {
        if let onScreen, onScreen.value == value {
            return [
                StageShownLayer(key: onScreen.key, value: onScreen.value, leaving: false, comesIn: false, waits: false),
                StageShownLayer(key: current.key, value: current.value, leaving: true, comesIn: false, waits: false),
            ]
        }
        return [
            StageShownLayer(key: current.key, value: current.value, leaving: true, comesIn: false, waits: next.waits),
            next,
        ]
    }
    guard let onScreen else { return [next] }
    if onScreen.value == value {
        return [StageShownLayer(key: onScreen.key, value: onScreen.value, leaving: false, comesIn: false, waits: false)]
    }
    return [StageShownLayer(key: onScreen.key, value: onScreen.value, leaving: onScreen.leaving,
                            comesIn: onScreen.comesIn, waits: next.waits), next]
}

/// 上游 startedLayers（:130-133）：等待中的最新层开始。
public func startedStageLayers<T: Equatable>(_ layers: [StageShownLayer<T>], key: Int) -> [StageShownLayer<T>] {
    guard let current = layers.last else { return layers }
    return current.key == key && current.waits ? started(layers) : layers
}

/// 上游 LEAVE_FALLBACK_MARGIN_MS（:136）。
public let stageLeaveFallbackMarginMs = 1000.0
