import Foundation
import SwiftUI
import UIKit
import QuartzCore

// MARK: - 渲染宿主基类（CADisplayLink 驱动，120Hz ProMotion）
// renderer 自驱动：addSubview 后即播；每帧从 inputProvider 拉最新 VisualizerInput，不走 SwiftUI 每帧刷新。

@MainActor
public open class VisualizerRenderHost: UIView, VisualizerRendering {

    public let mode: VisualizerMode
    private weak var inputProvider: VisualizerInputProviding?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    /// 子类覆盖：默认调参（对齐上游 tuning 默认值）
    open var defaultTuning: [String: JSONValue] { [:] }

    public init(mode: VisualizerMode) {
        self.mode = mode
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: VisualizerRendering

    public func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView {
        self.inputProvider = inputProvider
        startDisplayLink()
        return self
    }

    open func makeSettingsPanel(tuning: TuningBinding) -> AnyView? { nil }

    // MARK: 帧循环

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(displayLinkFrame(_:)))
        if #available(iOS 15.0, *) {
            // ProMotion：上限 120Hz，跟随内容动态降帧（对齐上游 120Hz 目标，掉帧率 <1%）
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayLinkFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt: Double
        if let last = lastTimestamp {
            dt = min(now - last, 0.05)
        } else {
            dt = 1.0 / 60.0
        }
        lastTimestamp = now
        let input = inputProvider?.currentInput ?? VisualizerInput()
        draw(input: input, dt: dt)
    }

    /// 子类覆写：每帧绘制。`dt` 秒，已钳制上限 0.05。
    open func draw(input: VisualizerInput, dt: Double) {}

    /// 当前输入（便捷访问）
    public var currentInput: VisualizerInput {
        inputProvider?.currentInput ?? VisualizerInput()
    }

    /// 视口尺寸（点）
    public var viewport: CGSize { bounds.size }

    deinit {
        displayLink?.invalidate()
    }
}
