import Foundation
import SwiftUI
import UIKit

// MARK: - 镜台 Diorama 渲染器（对齐上游 VisualizerDiorama.tsx + entry.tsx）

@MainActor
public final class DioramaRenderer: VisualizerRendering {
    public let mode: VisualizerMode = .diorama
    public var defaultTuning: [String: JSONValue] {
        DioramaTuningResolver.dictionary(.default)
    }

    public init() {}

    public func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView {
        let tuning = DioramaTuningResolver.resolve(
            AppEnvironment.shared.tunings.tuning(for: .diorama, defaults: defaultTuning))
        return DioramaMetalView(inputProvider: inputProvider, tuning: tuning)
    }

    public func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(DioramaSettingsPanel(binding: tuning))
    }
}

// MARK: - 设置面板（对齐上游 DioramaSettingsPanel / entry.tsx quick controls）

private struct DioramaSettingsPanel: View {
    let binding: TuningBinding
    @State private var tuning: DioramaTuning

    init(binding: TuningBinding) {
        self.binding = binding
        _tuning = State(initialValue: DioramaTuningResolver.resolve(binding.get()))
    }

    private func commit() {
        binding.patch(DioramaTuningResolver.dictionary(tuning))
    }

    var body: some View {
        Form {
            Section("相机与响应") {
                slider("运镜速度", value: $tuning.cameraSpeed, in: 0.55...1.85)
                slider("动效幅度", value: $tuning.motionAmount, in: 0.4...1.6)
                slider("音频响应", value: $tuning.audioReactivity, in: 0...1.5)
            }
            Section("粒子") {
                Toggle("显示粒子", isOn: $tuning.showParticles.onChange { commit() })
                slider("粒子密度", value: $tuning.particleDensityDouble, in: Double(DioramaLimits.particleDensityMin)...Double(DioramaLimits.particleDensityMax), step: Double(DioramaLimits.particleDensityStep))
                slider("粒子缩放", value: $tuning.particleScale, in: DioramaLimits.particleScaleMin...DioramaLimits.particleScaleMax)
                Toggle("粒子辉光", isOn: $tuning.particleGlowEnabled.onChange { commit() })
                slider("辉光强度", value: $tuning.particleGlowIntensity, in: DioramaLimits.particleGlowMin...DioramaLimits.particleGlowMax)
                slider("微尘圆周", value: $tuning.backgroundParticleCircumferenceDouble, in: Double(DioramaLimits.moteCircumferenceMin)...Double(DioramaLimits.moteCircumferenceMax), step: Double(DioramaLimits.moteCircumferenceStep))
                slider("微尘径向", value: $tuning.backgroundParticleRadialDouble, in: Double(DioramaLimits.moteRadialMin)...Double(DioramaLimits.moteRadialMax), step: Double(DioramaLimits.moteRadialStep))
            }
            Section("跟唱") {
                Toggle("普通辉光", isOn: $tuning.glowEnabled.onChange { commit() })
                slider("辉光跟唱", value: $tuning.glowIntensity, in: 0.1...1.5)
                Toggle("灵魂出窍", isOn: $tuning.soulEnabled.onChange { commit() })
                slider("出窍强度", value: $tuning.soulIntensity, in: 0.1...1.5)
                Toggle("当前字漂移", isOn: $tuning.soulActiveEnabled.onChange { commit() })
                Toggle("渐变跟唱", isOn: $tuning.gradientEnabled.onChange { commit() })
                slider("渐变强度", value: $tuning.gradientIntensity, in: 0.1...1.5)
                Toggle("关键字着色", isOn: $tuning.keywordColoringEnabled.onChange { commit() })
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 0.05) -> some View {
        VStack(alignment: .leading) {
            Text("\(title) \(value.wrappedValue, specifier: "%.2f")")
            Slider(value: value, in: range, step: step, onEditingChanged: { _ in commit() })
        }
    }
}

private extension DioramaTuning {
    var particleDensityDouble: Double {
        get { Double(particleDensity) }
        set { particleDensity = Int(newValue.rounded()) }
    }
    var backgroundParticleCircumferenceDouble: Double {
        get { Double(backgroundParticleCircumference) }
        set { backgroundParticleCircumference = Int(newValue.rounded()) }
    }
    var backgroundParticleRadialDouble: Double {
        get { Double(backgroundParticleRadial) }
        set { backgroundParticleRadial = Int(newValue.rounded()) }
    }
}
