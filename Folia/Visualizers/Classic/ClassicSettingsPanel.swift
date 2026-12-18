import Foundation
import SwiftUI

// MARK: - 流光 classic 设置面板（对齐上游 classic tuningDefinition 滑杆 / 开关）

struct ClassicSettingsPanel: View {
    let binding: TuningBinding

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        binding.get()[key]?.boolValue ?? fallback
    }
    private func double(_ key: String, _ fallback: Double) -> Double {
        binding.get()[key]?.doubleValue ?? fallback
    }

    var body: some View {
        Form {
            Toggle("逐词旋转", isOn: Binding(
                get: { bool("enableWordRotation", true) },
                set: { binding.patch(["enableWordRotation": .bool($0)]) }))
            Toggle("旧版排版", isOn: Binding(
                get: { bool("useLegacyLayout", false) },
                set: { binding.patch(["useLegacyLayout": .bool($0)]) }))
            Toggle("防止重叠", isOn: Binding(
                get: { bool("avoidOverlap", false) },
                set: { binding.patch(["avoidOverlap": .bool($0)]) }))
            HStack {
                Text("呼吸浮动")
                Slider(value: Binding(
                    get: { double("breathingFloatMultiplier", 1) },
                    set: { binding.patch(["breathingFloatMultiplier": .number($0)]) }),
                       in: 0...2)
                Text(String(format: "%.2f", double("breathingFloatMultiplier", 1)))
            }
            HStack {
                Text("词间距")
                Slider(value: Binding(
                    get: { double("wordSpacing", 0.7) },
                    set: { binding.patch(["wordSpacing": .number($0)]) }),
                       in: 0...2)
                Text(String(format: "%.2f", double("wordSpacing", 0.7)))
            }
        }
    }
}
