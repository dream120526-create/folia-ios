import Foundation
import SwiftUI
import UIKit
import Combine
import QuartzCore

// MARK: - 舞台宿主：背景层 → 视频背景层 → 歌词动画渲染器 → 软焦点转场

@MainActor
public final class StageHostModel: ObservableObject {
    public let provider = StageInputProvider()
    @Published public var layers: [StageShownLayer<String>] = []
    private var hosts: [Int: UIView] = [:]
    private let background = StageBackgroundView()
    private let videoLayer = StageVideoLayerView(frame: .identity)
    private var displayLink: CADisplayLink?
    private var currentStyleID = ""
    private var lastBackgroundSignature = ""
    private var lastTimestamp: CFTimeInterval?
    private let transition = StageLayerTransition.softFocus

    public init() {
        // UIKit 层面关闭交互：SwiftUI 的 allowsHitTesting(false) 不一定能拦住平台视图在
        // UIWindow.hitTest 里接住触摸；背景层一旦接住，外层播放页的「点舞台唤回 chrome」就永远收不到。
        background.isUserInteractionEnabled = false
    }

    public func start() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    deinit { displayLink?.invalidate() }

    @objc private func handleFrame(_ link: CADisplayLink) {
        provider.refresh()
        let input = provider.currentInput

        let now = CACurrentMediaTime()
        let dt = lastTimestamp.map { min(0.05, now - $0) } ?? 0.016
        lastTimestamp = now

        let bgSignature = "\(input.seed)|\(input.theme.backgroundColor)|\(input.theme.primaryColor)|\(input.theme.secondaryColor)"
        if bgSignature != lastBackgroundSignature {
            background.configure(theme: input.theme, seed: input.seed, coverUrl: input.coverUrl,
                                 hideShapes: false, disableVignette: false, paused: input.paused)
            lastBackgroundSignature = bgSignature
        }
        background.updateFrame(bands: input.audioBands, power: input.audioPower, dt: dt)

        updateVideoLayer(input: input)
        reconcileLayers()
    }

    /// 按全局样式 id（内置 rawValue 或模组 "mod:<modId>:<styleId>"）解析渲染器。
    private func reconcileLayers() {
        let styleID = AppEnvironment.shared.settings.value(AppSettings.visualizerMode)
        if styleID != currentStyleID || layers.isEmpty {
            currentStyleID = styleID
            layers = nextStageShownLayers(layers: layers, value: styleID, animate: true, waits: false)
        }
        let activeKeys = Set(layers.map(\.key))
        for key in hosts.keys where !activeKeys.contains(key) {
            hosts.removeValue(forKey: key)
        }
    }

    /// 惰性取 / 建某层宿主视图；SwiftUI 侧以 UIViewRepresentable 包一层叠加转场。
    public func host(for layer: StageShownLayer<String>) -> UIView? {
        if let host = hosts[layer.key] { return host }
        guard let renderer = AppEnvironment.shared.visualizers.renderer(forStyle: layer.value) else { return nil }
        let host = UIView(frame: .zero)
        host.backgroundColor = .clear
        host.isUserInteractionEnabled = false
        let rendererView = renderer.makeRendererView(inputProvider: provider)
        rendererView.isUserInteractionEnabled = false
        rendererView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(rendererView)
        hosts[layer.key] = host
        return host
    }

    public var backgroundView: StageBackgroundView { background }
    public var videoLayerView: StageVideoLayerView { videoLayer }
    public var transitionSpec: StageLayerTransition { transition }

    private func updateVideoLayer(input: VisualizerInput) {
        let settings = AppEnvironment.shared.settings
        let perSong = settings.value(AppSettings.videoLayerPerSong)
        let global = settings.value(AppSettings.videoLayerGlobal)
        let config = perSong[input.seed] ?? global

        let persist: (VideoLayerFrame) -> Void = { frame in
            let nextConfig = VideoLayerConfig(
                enabled: true, videoPath: config.videoPath, frame: frame,
                opacity: config.opacity, muted: config.muted)
            if perSong[input.seed] != nil {
                var next = perSong
                next[input.seed] = nextConfig
                settings.set(AppSettings.videoLayerPerSong, next)
            } else {
                settings.set(AppSettings.videoLayerGlobal, nextConfig)
            }
        }
        videoLayer.configure(videoPath: config.videoPath, enabled: config.enabled,
                              opacity: config.opacity, persistence: persist)
    }
}

/// 转场修饰：离开层 360ms 缓出模糊落出；进入层延迟 80ms、520ms 缓入模糊落定（上游 softFocus.ts）。
private struct StageLayerTransitionModifier: ViewModifier {
    let layer: StageShownLayer<String>
    let transition: StageLayerTransition

    private var opacity: Double {
        layer.leaving ? transition.leaveOpacity : (layer.comesIn ? transition.enterOpacity : 1)
    }
    private var blurRadius: Double {
        layer.leaving ? transition.leaveBlurPx : (layer.comesIn ? transition.enterBlurPx : 0)
    }
    private var scale: Double {
        layer.leaving ? transition.leaveScale : (layer.comesIn ? transition.enterScale : 1)
    }

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .blur(radius: blurRadius)
            .scaleEffect(scale)
            .animation(
                .easeOut(duration: layer.leaving ? transition.leaveDuration : transition.enterDuration)
                    .delay(layer.leaving ? transition.leaveDelay : transition.enterDelay),
                value: layer.leaving)
            .animation(
                .easeOut(duration: transition.enterDuration).delay(transition.enterDelay),
                value: layer.comesIn)
    }
}

private struct BackgroundRepresentable: UIViewRepresentable {
    weak var model: StageHostModel?
    func makeUIView(context: Context) -> StageBackgroundView {
        guard let model else { return StageBackgroundView() }
        return model.backgroundView
    }
    func updateUIView(_ uiView: StageBackgroundView, context: Context) {}
}

private struct VideoLayerRepresentable: UIViewRepresentable {
    weak var model: StageHostModel?
    var onTap: (() -> Void)?
    func makeUIView(context: Context) -> StageVideoLayerView {
        guard let model else { return StageVideoLayerView(frame: .identity) }
        return model.videoLayerView
    }
    func updateUIView(_ uiView: StageVideoLayerView, context: Context) {
        uiView.onTap = onTap
    }
}

private struct RendererHostRepresentable: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// 舞台合成视图（固定契约由 PlayerStageView 嵌入）。
public struct StageHostView: View {
    @StateObject private var model = StageHostModel()

    /// 点舞台任意位置（含启用中的视频背景层）时的回调；播放页用它唤回自动隐藏的 chrome。
    public var onStageTap: (() -> Void)?

    public init(onStageTap: (() -> Void)? = nil) {
        self.onStageTap = onStageTap
    }

    public var body: some View {
        ZStack {
            // 纯视觉 UIView 会默认接住触摸，导致外层 PlayerView 的「点舞台唤回 chrome」失效。
            // 背景 / 歌词渲染器没有交互，明确穿透；可拖动视频层保留自己的手势并转发单击。
            BackgroundRepresentable(model: model)
                .allowsHitTesting(false)
            VideoLayerRepresentable(model: model, onTap: onStageTap)
            ForEach(model.layers, id: \.key) { layer in
                if let host = model.host(for: layer) {
                    RendererHostRepresentable(view: host)
                        .allowsHitTesting(false)
                        .modifier(StageLayerTransitionModifier(layer: layer, transition: model.transitionSpec))
                }
            }
        }
        .contentShape(Rectangle())
        // 舞台自身接单击：所有平台视图都已关闭交互，触摸落到这一层，直接回调（不依赖外层手势能否穿透）。
        .onTapGesture { onStageTap?() }
        .onAppear { model.start() }
        .background(Color.black)
    }
}
