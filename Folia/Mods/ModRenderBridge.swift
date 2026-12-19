import Foundation
import SwiftUI
import UIKit
import CoreGraphics
import CoreText

// MARK: - 模组视觉器渲染桥
//
// 模组注册的 visualizer/background/layer 经 ModRegistration 包成 VisualizerRendering。
// 渲染：模组 DOM 操作同步进 MirrorTree；ModStageView 每帧按镜像树用 CoreText 绘制文本与容器。
// CSS 子集与映射决议见 docs/reports/mods-sync-theme.md。

@MainActor
final class ModVisualizerRenderer: VisualizerRendering {
    // 契约枚举无模组用例位；真实身份以 styleID 为准（"mod:<modId>:<localId>"）。
    let mode: VisualizerMode = .classic
    let styleID: String
    let styleDisplayName: String
    let defaultTuning: [String: JSONValue]
    private let context: ModRuntimeContext
    private let registration: ModRegistration

    init(context: ModRuntimeContext, registration: ModRegistration) {
        self.context = context
        self.registration = registration
        self.styleID = "mod:\(registration.modId):\(registration.localId)"
        let label = (registration.def["label"] as? String) ?? registration.localId
        self.styleDisplayName = label
        self.defaultTuning = Self.defaults(from: registration.def)
    }

    func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView {
        ModStageView(context: context, registration: registration, inputProvider: inputProvider)
    }

    /// 该渲染器是否归属指定上下文实例（teardown 摘除注册表条目时防误删新实例）。
    func isOwned(by context: ModRuntimeContext) -> Bool {
        self.context === context
    }

    func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        guard let settings = registration.def["settings"] as? [[String: Any]], !settings.isEmpty else {
            return nil
        }
        return AnyView(ModSettingsPanel(settings: settings, tuning: tuning))
    }

    // MARK: - 调参默认值（对齐上游 settings defaultValue 合并）

    private static func defaults(from def: [String: Any]) -> [String: JSONValue] {
        guard let settings = def["settings"] as? [[String: Any]] else { return [:] }
        var out: [String: JSONValue] = [:]
        for field in settings {
            guard let key = field["key"] as? String else { continue }
            out[key] = Self.defaultValue(field)
        }
        return out
    }

    private static func defaultValue(_ field: [String: Any]) -> JSONValue {
        switch field["type"] as? String {
        case "boolean":
            return .bool((field["defaultValue"] as? Bool) ?? false)
        case "number":
            return .number((field["defaultValue"] as? Double) ?? (field["min"] as? Double) ?? 0)
        case "select":
            if let options = field["options"] as? [[String: Any]],
               let first = options.first?["value"] as? String {
                return .string(first)
            }
            return .string("")
        case "color":
            return .string((field["defaultValue"] as? String) ?? "#ffffff")
        default:
            return .string((field["defaultValue"] as? String) ?? "")
        }
    }
}

/// 模组舞台视图：CADisplayLink 驱动，从 provider 拉输入，回调模组帧监听，再绘制镜像树。
@MainActor
final class ModStageView: UIView {
    private let context: ModRuntimeContext
    private let registration: ModRegistration
    private let inputProvider: VisualizerInputProviding
    private var displayLink: CADisplayLink?

    init(context: ModRuntimeContext, registration: ModRegistration, inputProvider: VisualizerInputProviding) {
        self.context = context
        self.registration = registration
        self.inputProvider = inputProvider
        super.init(frame: .zero)
        backgroundColor = .clear
        context.attachMount(registration)
        startDisplayLink()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不可用") }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            // 离开窗口即停链：断开 RunLoop → CADisplayLink → self 的保留环，避免泄漏和后台空耗。
            displayLink?.invalidate()
            displayLink = nil
        } else if displayLink == nil {
            startDisplayLink()
        }
    }

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let input = inputProvider.currentInput
        context.advanceFrame(timestamp: link.timestamp, input)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        let tree = context.renderTree()
        ModMirrorRenderer.draw(tree: tree, in: rect, context: cg)
    }
}

// MARK: - 模组设置面板（按上游 FoliumSetting schema 渲染声明式表单）

struct ModSettingsPanel: View {
    let settings: [[String: Any]]
    let tuning: TuningBinding

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(settings.indices, id: \.self) { index in
                let field = settings[index]
                ModSettingRow(field: field, tuning: tuning)
            }
        }
        .padding(.vertical, 8)
    }
}

struct ModSettingRow: View {
    let field: [String: Any]
    let tuning: TuningBinding

    private var key: String { field["key"] as? String ?? "" }
    private var label: String { field["label"] as? String ?? key }
    private var type: String { field["type"] as? String ?? "text" }

    private func current() -> JSONValue {
        tuning.get()[key] ?? .null
    }

    private func patch(_ value: JSONValue) {
        tuning.patch([key: value])
    }

    var body: some View {
        switch type {
        case "boolean":
            Toggle(label, isOn: Binding(
                get: { current().boolValue ?? false },
                set: { patch(.bool($0)) }))
        case "number":
            let lo = (field["min"] as? Double) ?? 0
            let hi = (field["max"] as? Double) ?? 100
            let step = (field["step"] as? Double) ?? 1
            let value = current().doubleValue ?? lo
            VStack(alignment: .leading) {
                Text(label)
                Slider(value: Binding(
                    get: { value },
                    set: { patch(.number(Swift.min(hi, Swift.max(lo, $0)))) }),
                       in: lo...hi, step: step)
                Text(String(format: "%.2f", value)).font(.caption)
            }
        case "select":
            let options = (field["options"] as? [[String: Any]]) ?? []
            let optionsPairs: [(String, String)] = options.compactMap { opt in
                guard let value = opt["value"] as? String else { return nil }
                let text = opt["label"] as? String ?? value
                return (value, text)
            }
            Picker(label, selection: Binding(
                get: { current().stringValue ?? optionsPairs.first?.0 ?? "" },
                set: { patch(.string($0)) })) {
                ForEach(optionsPairs, id: \.0) { pair in
                    Text(pair.1).tag(pair.0)
                }
            }
            .pickerStyle(.menu)
        case "color":
            TextField(label, text: Binding(
                get: { current().stringValue ?? "#ffffff" },
                set: { patch(.string($0)) }))
            .textFieldStyle(.roundedBorder)
        default:
            TextField(label, text: Binding(
                get: { current().stringValue ?? "" },
                set: { patch(.string($0)) }))
            .textFieldStyle(.roundedBorder)
        }
    }
}

// MARK: - 镜像树绘制器（CoreText）

enum ModMirrorRenderer {
    static func uiColor(css: String) -> UIColor {
        var s = css.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("rgb") {
            guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") else { return .white }
            let parts = s[s.index(after: open)..<close]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3,
                  let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]) else { return .white }
            let a = parts.count >= 4 ? (Double(parts[3]) ?? 1) : 1
            return UIColor(red: CGFloat(min(255, max(0, r)) / 255),
                           green: CGFloat(min(255, max(0, g)) / 255),
                           blue: CGFloat(min(255, max(0, b)) / 255),
                           alpha: CGFloat(min(1, max(0, a))))
        }
        guard s.hasPrefix("#") else { return .white }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        // 6 位 hex 补 alpha 再按 RRGGBBAA 移位，否则 RGB/Alpha 全错位（黑 #000000 会变成 alpha=0）。
        if s.count == 6 { s += "ff" }
        guard s.count == 8, let v = UInt32(s, radix: 16) else { return .white }
        return UIColor(
            red: CGFloat((v >> 24) & 0xFF) / 255,
            green: CGFloat((v >> 16) & 0xFF) / 255,
            blue: CGFloat((v >> 8) & 0xFF) / 255,
            alpha: CGFloat(v & 0xFF) / 255)
    }

    static func draw(tree: MirrorTree, in rect: CGRect, context: CGContext) {
        func visit(_ node: MirrorNode, frame: CGRect) {
            // 容器背景
            if let bg = node.style["backgroundColor"], !bg.isEmpty {
                context.setFillColor(uiColor(css: bg).cgColor)
                context.fill(frame)
            }
            // 文本节点：attributed string 绘制
            if node.isTextNode || node.text != nil {
                drawText(node, in: frame, context: context)
            }
            // 子节点纵向堆叠、水平居中（CSS 子集）
            let children = node.children.filter { !$0.isTextNode }
            if !children.isEmpty {
                var y = frame.minY
                let fontSize = node.children.compactMap { Double($0.style["fontSize"] ?? "") }.first ?? 16
                for child in children {
                    let childHeight = fontSize + 8
                    let childFrame = CGRect(x: frame.midX - frame.width / 2, y: y,
                                           width: frame.width, height: childHeight)
                    visit(child, frame: childFrame)
                    y += childHeight
                }
            }
        }
        visit(tree.root, frame: rect)
    }

    private static func drawText(_ node: MirrorNode, in frame: CGRect, context: CGContext) {
        guard let text = node.text, !text.isEmpty else { return }
        let fontSize = Double(node.style["fontSize"] ?? "16") ?? 16
        let weight = node.style["fontWeight"]
        let traits: CTFontSymbolicTraits = (weight == "bold" || weight == "700" || weight == "800")
            ? .traitBold : []
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let color = node.style["color"].map { uiColor(css: $0) } ?? .white
        let shadow = node.style["textShadow"]

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.cgColor
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        let x = frame.midX - lineWidth / 2
        let y = frame.midY - fontSize / 2
        context.saveGState()
        if let shadow, !shadow.isEmpty {
            context.setShadow(offset: CGSize(width: 1, height: 1), blur: 2, color: color.cgColor)
        }
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
