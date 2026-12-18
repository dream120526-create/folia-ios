import Foundation
import SwiftUI

// MARK: - 心象 cadenza 设置面板（对齐上游 cadenza tuningDefinition）

struct CadenzaSettingsPanel: View {
    let binding: TuningBinding

    private func double(_ key: String, _ fallback: Double) -> Double {
        binding.get()[key]?.doubleValue ?? fallback
    }

    var body: some View {
        Form {
            HStack {
                Text("字号")
                Slider(value: Binding(
                    get: { double("fontScale", 1.12) },
                    set: { binding.patch(["fontScale": .number($0)]) }), in: 0.5...2)
                Text(String(format: "%.2f", double("fontScale", 1.12)))
            }
            HStack {
                Text("宽度占比")
                Slider(value: Binding(
                    get: { double("widthRatio", 0.72) },
                    set: { binding.patch(["widthRatio": .number($0)]) }), in: 0.3...1)
                Text(String(format: "%.2f", double("widthRatio", 0.72)))
            }
            HStack {
                Text("动效幅度")
                Slider(value: Binding(
                    get: { double("motionAmount", 1) },
                    set: { binding.patch(["motionAmount": .number($0)]) }), in: 0...2)
                Text(String(format: "%.2f", double("motionAmount", 1)))
            }
            HStack {
                Text("发光强度")
                Slider(value: Binding(
                    get: { double("glowIntensity", 1) },
                    set: { binding.patch(["glowIntensity": .number($0)]) }), in: 0...1.6)
                Text(String(format: "%.2f", double("glowIntensity", 1)))
            }
            HStack {
                Text("光束强度")
                Slider(value: Binding(
                    get: { double("beamIntensity", 0) },
                    set: { binding.patch(["beamIntensity": .number($0)]) }), in: 0...1.6)
                Text(String(format: "%.2f", double("beamIntensity", 0)))
            }
        }
    }
}
