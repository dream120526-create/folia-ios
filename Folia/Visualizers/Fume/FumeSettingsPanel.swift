import Foundation
import SwiftUI

// MARK: - 浮名 fume 设置面板（对齐上游 fume tuningDefinition）

struct FumeSettingsPanel: View {
    let binding: TuningBinding

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        binding.get()[key]?.boolValue ?? fallback
    }
    private func double(_ key: String, _ fallback: Double) -> Double {
        binding.get()[key]?.doubleValue ?? fallback
    }
    private func string(_ key: String, _ fallback: String) -> String {
        binding.get()[key]?.stringValue ?? fallback
    }

    var body: some View {
        Form {
            Toggle("隐藏标点", isOn: Binding(
                get: { bool("hidePrintSymbols", false) },
                set: { binding.patch(["hidePrintSymbols": .bool($0)]) }))
            Toggle("关闭几何背景", isOn: Binding(
                get: { bool("disableGeometricBackground", true) },
                set: { binding.patch(["disableGeometricBackground": .bool($0)]) }))
            Picker("相机追踪", selection: Binding(
                get: { string("cameraTrackingMode", "smooth") },
                set: { binding.patch(["cameraTrackingMode": .string($0)]) })) {
                Text("平滑").tag("smooth")
                Text("步进").tag("stepped")
            }
            HStack {
                Text("背景透明度")
                Slider(value: Binding(
                    get: { double("backgroundObjectOpacity", 0.5) },
                    set: { binding.patch(["backgroundObjectOpacity": .number($0)]) }), in: 0...1)
                Text(String(format: "%.2f", double("backgroundObjectOpacity", 0.5)))
            }
            HStack {
                Text("已唱保留")
                Slider(value: Binding(
                    get: { double("textHoldRatio", 1) },
                    set: { binding.patch(["textHoldRatio": .number($0)]) }), in: 0...1)
                Text(String(format: "%.2f", double("textHoldRatio", 1)))
            }
            HStack {
                Text("相机速度")
                Slider(value: Binding(
                    get: { double("cameraSpeed", 1) },
                    set: { binding.patch(["cameraSpeed": .number($0)]) }), in: 0.55...1.85)
                Text(String(format: "%.2f", double("cameraSpeed", 1)))
            }
            HStack {
                Text("发光强度")
                Slider(value: Binding(
                    get: { double("glowIntensity", 1) },
                    set: { binding.patch(["glowIntensity": .number($0)]) }), in: 0...1.8)
                Text(String(format: "%.2f", double("glowIntensity", 1)))
            }
            HStack {
                Text("主词缩放")
                Slider(value: Binding(
                    get: { double("heroScale", 1) },
                    set: { binding.patch(["heroScale": .number($0)]) }), in: 0.82...1.32)
                Text(String(format: "%.2f", double("heroScale", 1)))
            }
        }
    }
}
