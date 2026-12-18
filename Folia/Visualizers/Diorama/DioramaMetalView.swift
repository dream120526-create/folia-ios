import Foundation
import SwiftUI
import UIKit
import Metal
import MetalKit
import Combine
import simd
import QuartzCore

// MARK: - 镜台 MetalKit 渲染视图（点精灵编队 + 微尘 + 节拍涟漪）

@MainActor
public final class DioramaMetalView: MTKView, MTKViewDelegate {
    private weak var provider: VisualizerInputProviding?
    private var model: DioramaParticleModel
    private var pipeline: MTLRenderPipelineState?
    private var commandQueue: MTLCommandQueue?
    private var lastTimestamp: CFTimeInterval?
    private var beatCancellable: AnyCancellable?

    public init(inputProvider: VisualizerInputProviding, tuning: DioramaTuning) {
        self.provider = inputProvider
        self.model = DioramaParticleModel(seed: inputProvider.currentInput.seed, tuning: tuning)
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        commonInit()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func commonInit() {
        delegate = self
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0.043, green: 0.043, blue: 0.063, alpha: 1)
        autoResizeDrawable = true
        preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
        framebufferOnly = true
        setupPipeline()
        subscribeBeats()
    }

    private func setupPipeline() {
        guard let device else { return }
        commandQueue = device.makeCommandQueue()
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "DioramaPipeline"
        descriptor.vertexFunction = device.makeDefaultLibrary()?.makeFunction(name: "dioramaVertex")
        descriptor.fragmentFunction = device.makeDefaultLibrary()?.makeFunction(name: "dioramaFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let color = descriptor.colorAttachments[0]
        color?.isBlendingEnabled = true
        color?.sourceRGBBlendFactor = .sourceAlpha
        color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color?.sourceAlphaBlendFactor = .one
        color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            FoliaLog.info("Diorama", "pipeline build failed: \(error)")
        }
    }

    private func subscribeBeats() {
        guard let analysis = AppEnvironment.shared.analysis else { return }
        beatCancellable = analysis.beatPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.model.registerBeat(event)
            }
    }

    // MARK: MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let provider, let device, let pipeline, let commandQueue else { return }
        let input = provider.currentInput
        let tuning = DioramaTuningResolver.resolve(
            AppEnvironment.shared.tunings.tuning(for: .diorama, defaults: DioramaTuningResolver.dictionary(.default)))
        model.update(tuning: tuning)

        let now = CACurrentMediaTime()
        let dt = lastTimestamp.map { min(0.05, now - $0) } ?? 0.016
        lastTimestamp = now
        model.step(input: input, dt: dt)

        let vertices = model.vertices(input: input)
        guard !vertices.isEmpty else { return }

        let active = input.currentLineIndex
        let cameraZ = Double(active) * dioramaStepDistance - 5.2
        let aspect = Double(drawableSize.width) / max(1, Double(drawableSize.height))
        let mvp = dioramaMVP(aspect: aspect, cameraZ: Float(cameraZ))

        guard let buffer = commandQueue.makeCommandBuffer(),
              let drawable = currentDrawable,
              let renderDescriptor = currentRenderPassDescriptor,
              let encoder = buffer.makeRenderCommandEncoder(descriptor: renderDescriptor) else { return }
        encoder.setRenderPipelineState(pipeline)
        vertices.withUnsafeBytes { raw in
            guard let baseAddress = raw.baseAddress else { return }
            encoder.setVertexBytes(baseAddress, length: raw.count, index: 0)
        }
        var uniforms = mvp
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<float4x4>.stride, index: 1)
        encoder.drawPrimitives(type: MTLPrimitiveType.point, vertexStart: 0, vertexCount: vertices.count)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

/// 上游视角投影：相机沿飞行轴退到读头后方 HERO_DISTANCE（5.2，cameraPath.ts:45）。
private func dioramaMVP(aspect: Double, cameraZ: Float) -> float4x4 {
    let fov = 60.0 * Double.pi / 180.0
    let f = 1 / tan(fov / 2)
    let near: Float = 0.1
    let far: Float = 60
    var proj = matrix_identity_float4x4
    proj[0][0] = Float(f / aspect)
    proj[1][1] = Float(f)
    proj[2][2] = -(far + near) / (far - near)
    proj[2][3] = -1
    proj[3][2] = -(2 * far * near) / (far - near)

    let view = matrix4x4Translation(x: 0, y: 0, z: -cameraZ)
    return proj * view
}

private func matrix4x4Translation(x: Float, y: Float, z: Float) -> float4x4 {
    var m = matrix_identity_float4x4
    m[3][0] = x; m[3][1] = y; m[3][2] = z
    return m
}
