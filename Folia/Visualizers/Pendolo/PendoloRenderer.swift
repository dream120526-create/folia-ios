import Foundation
import SwiftUI
import UIKit

// MARK: - 时计 Pendolo 渲染器（对齐上游 VisualizerPendolo.tsx + entry.tsx）

@MainActor
public final class PendoloRenderer: VisualizerRendering {
    public let mode: VisualizerMode = .pendolo
    public var defaultTuning: [String: JSONValue] {
        PendoloTuningResolver.dictionary(.default)
    }

    public init() {}

    public func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView {
        PendoloStageView(inputProvider: inputProvider)
    }

    public func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(PendoloSettingsPanel(binding: tuning))
    }
}

// MARK: - 设置面板（对齐上游 PendoloSettingsPanel / entry.tsx quick controls）

private struct PendoloSettingsPanel: View {
    let binding: TuningBinding
    @State private var tuning: PendoloTuning

    init(binding: TuningBinding) {
        self.binding = binding
        _tuning = State(initialValue: PendoloTuningResolver.resolve(binding.get()))
    }

    private func commit() {
        binding.patch(PendoloTuningResolver.dictionary(tuning))
    }

    var body: some View {
        Form {
            Section("表盘布局") {
                slider("弧线半径", value: $tuning.arcRadius, in: 0.25...0.80)
                slider("弧线角度", value: $tuning.arcAngleDeg, in: 40...160, step: 1)
                slider("轮心 X", value: $tuning.wheelCenterX, in: -0.30...0.50)
                slider("轮心 Y", value: $tuning.wheelCenterY, in: 0.20...0.80)
                Toggle("镜像布局", isOn: $tuning.mirrorLayout.onChange { commit() })
            }
            Section("齿轮与指针") {
                slider("擒纵弹性", value: $tuning.tickSnappiness, in: 0.5...2.0)
                slider("活动句缩放", value: $tuning.activeScale, in: 1.00...1.60)
                Picker("齿轮装饰", selection: $tuning.showGearDecor.onChange { commit() }) {
                    Text("无").tag(PendoloGearDecor.none)
                    Text("简约").tag(PendoloGearDecor.subtle)
                    Text("完整").tag(PendoloGearDecor.full)
                }
                Toggle("中心渐变", isOn: $tuning.showCenterGradient.onChange { commit() })
                Toggle("封面压表盘", isOn: $tuning.showCoverOnWatchFace.onChange { commit() })
                Toggle("线条辉光", isOn: $tuning.enableLineGlow.onChange { commit() })
            }
            Section("倾斜与视差") {
                slider("倾斜角度", value: $tuning.tiltDeg, in: -PendoloLimits.tiltLimitDeg...PendoloLimits.tiltLimitDeg, step: 1)
                slider("倾斜轴向", value: $tuning.tiltAxisDeg, in: -90...90, step: 1)
                slider("分层视差", value: $tuning.parallaxDepth, in: 0...2)
                Toggle("轮心视角", isOn: $tuning.hubView.onChange { commit() })
                slider("视角高度", value: $tuning.hubViewHeight, in: PendoloLimits.hubViewHeightMin...PendoloLimits.hubViewHeightMax)
                slider("视角后退", value: $tuning.hubViewBack, in: PendoloLimits.hubViewBackMin...PendoloLimits.hubViewBackMax)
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
