import Foundation
import SwiftUI
import UIKit
import QuartzCore

// MARK: - 云阶 Partita 渲染器（对齐上游 VisualizerPartita.tsx + PartitaChunk.tsx）

/// 词着色：theme.wordColors 命中词用其颜色，否则回退主题 accentColor（上游 resolveWordColor）。
func partitaResolveWordColor(text: String, theme: Theme) -> Color {
    if let entry = theme.wordColors?.first(where: { $0.word == text }) {
        return Color(css: entry.color)
    }
    return Color(css: theme.accentColor)
}

/// 上游歌词容器浮动（VisualizerPartita.tsx:157-177）：按强度的距离 / 周期 / 缓动。
private struct PartitaFloatConfig {
    let distance: Double
    let duration: Double
}

private func partitaFloatConfig(_ intensity: String) -> PartitaFloatConfig {
    switch intensity {
    case "calm": return PartitaFloatConfig(distance: 10, duration: 8.5)
    case "chaotic": return PartitaFloatConfig(distance: 18, duration: 5.8)
    default: return PartitaFloatConfig(distance: 14, duration: 7.0)
    }
}

@MainActor
public final class PartitaRenderer: VisualizerRendering {
    public let mode: VisualizerMode = .partita
    public var defaultTuning: [String: JSONValue] {
        PartitaTuningResolver.dictionary(.default)
    }

    public init() {}

    public func makeRendererView(inputProvider: VisualizerInputProviding) -> UIView {
        PartitaStageView(inputProvider: inputProvider)
    }

    public func makeSettingsPanel(tuning: TuningBinding) -> AnyView? {
        AnyView(PartitaSettingsPanel(binding: tuning))
    }
}

// MARK: - 舞台视图（自驱动 CADisplayLink；不依赖 SwiftUI 每帧刷新）

private final class PartitaStageView: UIView {
    private weak var provider: VisualizerInputProviding?
    private let cache = PartitaLayoutCache()
    private var displayLink: CADisplayLink?
    private var container: UIView!
    private var chunkViews: [String: PartitaChunkView] = [:]
    private var lastActiveKey: String?
    private var lastLayoutSignature = ""

    init(inputProvider: VisualizerInputProviding) {
        self.provider = inputProvider
        super.init(frame: .zero)
        backgroundColor = .clear
        setupContainer()
        startDisplayLink()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupContainer() {
        container = UIView(frame: bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(container)
    }

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    deinit { displayLink?.invalidate() }

    override func layoutSubviews() {
        super.layoutSubviews()
        container.frame = bounds
        layoutChunks()
    }

    @objc private func handleFrame(_ link: CADisplayLink) {
        guard let provider else { return }
        let input = provider.currentInput
        let tuning = PartitaTuningResolver.resolve(
            AppEnvironment.shared.tunings.tuning(for: .partita, defaults: PartitaTuningResolver.dictionary(.default)))

        guard let activeLine = activeLine(from: input) else {
            showEmptyState(input: input)
            return
        }
        lastActiveKey = activeLine.fullText

        let layout = cache.getOrBuild(line: activeLine, theme: input.theme,
                                      windowHeight: bounds.height, tuning: tuning)
        let signature = layout.columns.map { $0.id }.joined(separator: ",")
        if signature != lastLayoutSignature {
            rebuildChunks(layout: layout, input: input, tuning: tuning)
            lastLayoutSignature = signature
            applyFloatAnimation(intensity: input.theme.animationIntensity)
        }
        updateChunkState(layout: layout, input: input)
    }

    private func activeLine(from input: VisualizerInput) -> LyricLine? {
        guard input.currentLineIndex >= 0, input.currentLineIndex < input.lines.count else { return nil }
        return input.lines[input.currentLineIndex]
    }

    private func currentTuning() -> PartitaTuning {
        PartitaTuningResolver.resolve(
            AppEnvironment.shared.tunings.tuning(for: .partita, defaults: PartitaTuningResolver.dictionary(.default)))
    }

    private func rebuildChunks(layout: PartitaSequentialLayout, input: VisualizerInput, tuning: PartitaTuning) {
        container.subviews.forEach { $0.removeFromSuperview() }
        chunkViews.removeAll()
        var rows: [PartitaOverlapRow] = []

        for column in layout.columns {
            for chunk in column.words {
                let view = PartitaChunkView(chunk: chunk, theme: input.theme, tuning: tuning)
                container.addSubview(view)
                chunkViews[chunk.config.id] = view

                let widthsEm = chunk.displayWords.map { word in
                    measureWordEm(word.text, fontSize: referenceFontSize(input: input))
                }
                let wordConfigs = buildPartitaWordConfigs(displayWords: chunk.displayWords,
                                                          rowConfig: chunk.config,
                                                          intensity: input.theme.animationIntensity)
                rows.append(PartitaOverlapRow(
                    widthsEm: widthsEm, wordConfigs: wordConfigs, config: chunk.config,
                    rtl: partitaIsRTL(chunk.displayWords.map { $0.text }.joined(separator: " "))))
            }
        }

        guard tuning.avoidOverlap else { return }
        let spacing = getPartitaOverlapSpacing(rows: rows)
        for (index, rowSpacing) in spacing.enumerated() {
            let chunk = layout.columns.first?.words[index]
            chunkViews[chunk?.config.id ?? ""]?.applyOverlapSpacing(rowSpacing)
        }
    }

    private func updateChunkState(layout: PartitaSequentialLayout, input: VisualizerInput) {
        let time = input.currentTime
        for column in layout.columns {
            for chunk in column.words {
                guard let view = chunkViews[chunk.config.id] else { continue }
                view.applyStatus(time: time, input: input)
            }
        }
    }

    private func referenceFontSize(input: VisualizerInput) -> Double {
        let densityScale = layoutDensityScale(layout: currentLayout())
        return 2.5 * densityScale * input.lyricsFontScale * 16
    }

    private func currentLayout() -> PartitaSequentialLayout {
        guard let resolved = provider,
              let activeLine = activeLine(from: resolved.currentInput) else { return .empty }
        return cache.getOrBuild(line: activeLine, theme: resolved.currentInput.theme,
                                windowHeight: bounds.height, tuning: currentTuning())
    }

    private func layoutDensityScale(layout: PartitaSequentialLayout) -> Double {
        layout.totalGraphemes > 40 ? 0.8 : 1.0
    }

    private func applyFloatAnimation(intensity: String) {
        let config = partitaFloatConfig(intensity)
        let yValues: [NSNumber] = [NSNumber(value: 0), NSNumber(value: -config.distance), NSNumber(value: 0), NSNumber(value: config.distance * 0.45), NSNumber(value: 0)]
        let scaleValues: [NSNumber] = [1, 1.01, 1, 0.995, 1]
        let yAnim = CAKeyframeAnimation(keyPath: "transform.translation.y")
        yAnim.values = yValues
        yAnim.duration = config.duration
        yAnim.repeatCount = .infinity
        yAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnim.values = scaleValues
        scaleAnim.duration = config.duration
        scaleAnim.repeatCount = .infinity
        scaleAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        container.layer.removeAnimation(forKey: "partitaFloat")
        container.layer.add(yAnim, forKey: "partitaFloatY")
        container.layer.add(scaleAnim, forKey: "partitaFloatScale")
    }

    private func showEmptyState(input: VisualizerInput) {
        guard lastActiveKey != nil else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        chunkViews.removeAll()
        lastLayoutSignature = ""
        let label = UILabel()
        label.text = "等待音乐"
        label.textColor = Color(css: input.theme.secondaryColor).uiColor
        let densityScale = 1.0
        label.font = UIFont.systemFont(ofSize: CGFloat(1.2 * densityScale * input.lyricsFontScale * 16), weight: .medium)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.textAlignment = .center
        container.addSubview(label)
        lastActiveKey = nil
    }

    private func measureWordEm(_ text: String, fontSize: Double) -> Double {
        guard !text.isEmpty else { return 0 }
        let reference = 100.0
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: CGFloat(reference), weight: .bold)
        ]
        let width = NSAttributedString(string: text, attributes: attrs).size().width
        return width / reference
    }

    private func layoutChunks() {
        guard !chunkViews.isEmpty else { return }
        let viewWidth = bounds.width
        let viewHeight = bounds.height
        let columnGap: CGFloat = 32
        var cursorX = (viewWidth - totalChunksWidth(columnGap: columnGap)) / 2
        for column in layoutColumns() {
            var cursorY: CGFloat = viewHeight / 2
            let chunkWidths = column.words.compactMap { chunkViews[$0.config.id] }
            let totalHeight = chunkWidths.reduce(0) { $0 + $1.intrinsicContentSize.height }
            cursorY = (viewHeight - totalHeight) / 2
            for chunk in column.words {
                guard let view = chunkViews[chunk.config.id] else { continue }
                let size = view.intrinsicContentSize
                view.frame = CGRect(x: cursorX, y: cursorY, width: size.width, height: size.height)
                cursorY += size.height
            }
            cursorX += maxChunkWidth(column) + columnGap
        }
    }

    private func layoutColumns() -> [PartitaColumn] {
        currentLayout().columns
    }

    private func totalChunksWidth(columnGap: CGFloat) -> CGFloat {
        layoutColumns().reduce(0) { $0 + maxChunkWidth($1) } + columnGap * CGFloat(max(layoutColumns().count - 1, 0))
    }

    private func maxChunkWidth(_ column: PartitaColumn) -> CGFloat {
        column.words.compactMap { chunkViews[$0.config.id] }.map { $0.intrinsicContentSize.width }.max() ?? 0
    }
}

// MARK: - 单个 chunk（对齐 PartitaChunk.tsx）

private final class PartitaChunkView: UIView {
    private let chunk: PartitaChunk
    private let theme: Theme
    private let tuning: PartitaTuning
    private var wordLabels: [UILabel] = []
    private var guideLayers: [CAShapeLayer] = []
    private var rowSpacing: PartitaRowSpacing?
    private var status: ChunkStatus = .waiting

    enum ChunkStatus { case waiting, active, passed }

    init(chunk: PartitaChunk, theme: Theme, tuning: PartitaTuning) {
        self.chunk = chunk
        self.theme = theme
        self.tuning = tuning
        super.init(frame: .zero)
        buildWords()
        buildGuideLines()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildWords() {
        let fontSize = chunkFontSize()
        for word in chunk.displayWords {
            let label = UILabel()
            label.text = word.text
            label.font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
            label.textAlignment = .center
            label.lineBreakMode = .byClipping
            addSubview(label)
            wordLabels.append(label)
        }
        arrangeWords()
    }

    private func arrangeWords() {
        let gap: CGFloat = 12
        var x: CGFloat = 0
        for label in wordLabels {
            let size = label.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            label.frame = CGRect(x: x, y: 0, width: size.width, height: size.height)
            x += size.width + gap
        }
        intrinsicWidth = x - gap
        intrinsicHeight = wordLabels.map { $0.frame.height }.max() ?? 0
    }

    private var intrinsicWidth: CGFloat = 0
    private var intrinsicHeight: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        CGSize(width: intrinsicWidth, height: intrinsicHeight)
    }

    private func chunkFontSize() -> CGFloat {
        // 上游 mainFontSize：clamp(2.5*ds*fs rem, 5.5*ds*fs vw, 4.5*ds*fs rem)；此处取 rem 基准。
        CGFloat(2.5 * chunkConfigScale() * 16)
    }

    private func chunkConfigScale() -> Double { chunk.config.scale }

    private func buildGuideLines() {
        guard tuning.showGuideLines else { return }
        let guidePosition = chunk.rowIndex % 2 == 0 ? "left" : "right"
        for orientation in ["vertical", "horizontal"] {
            let layer = CAShapeLayer()
            layer.backgroundColor = UIColor.white.cgColor
            if orientation == "vertical" {
                layer.frame = CGRect(x: guidePosition == "left" ? -8 : bounds.width - 1, y: -16, width: 1, height: 32)
            } else {
                layer.frame = CGRect(x: guidePosition == "left" ? -16 : -8, y: -8, width: bounds.width + 36, height: 1)
            }
            layer.opacity = 0
            self.layer.addSublayer(layer)
            guideLayers.append(layer)
        }
    }

    func applyOverlapSpacing(_ spacing: PartitaRowSpacing) {
        rowSpacing = spacing
        setNeedsLayout()
    }

    func applyStatus(time: Double, input: VisualizerInput) {
        let startTime = chunk.words.first?.startTime ?? 0
        let endTime = chunk.words.last?.endTime ?? startTime
        let lookahead = 0.18
        let nextStatus: ChunkStatus
        if time >= startTime - lookahead, time <= endTime {
            nextStatus = .active
        } else if time > endTime {
            nextStatus = .passed
        } else {
            nextStatus = .waiting
        }
        status = nextStatus

        let config = chunk.config
        let targetOpacity: CGFloat = nextStatus == .waiting ? 0 : 1
        let targetScale: CGFloat = nextStatus == .waiting ? 0.85 : 1
        let targetX: CGFloat = nextStatus == .waiting
            ? config.x + (guidePosition() == "left" ? -40 : 40)
            : config.x
        let targetY: CGFloat = config.y

        CATransaction.begin()
        if nextStatus == .active {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.stiffness = 200
            spring.damping = 20
            spring.fromValue = layer.transform
            spring.toValue = CATransform3DMakeRotation(config.rotate * Double.pi / 180, 0, 0, 1)
            spring.duration = 0.1
            layer.add(spring, forKey: "partitaChunkSpring")
        }
        UIView.animate(withDuration: nextStatus == .active ? 0.1 : 0.4,
                       delay: 0,
                       options: nextStatus == .active ? .curveEaseOut : .curveEaseOut) {
            self.alpha = targetOpacity
            self.transform = CGAffineTransform(translationX: targetX, y: targetY)
                .scaledBy(x: targetScale, y: targetScale)
                .rotated(by: config.rotate * Double.pi / 180)
        }
        CATransaction.commit()

        updateWordColors(time: time, input: input)
        updateGuideColors()
    }

    private func guidePosition() -> String {
        chunk.rowIndex % 2 == 0 ? "left" : "right"
    }

    private func updateWordColors(time: Double, input: VisualizerInput) {
        for (index, word) in chunk.displayWords.enumerated() {
            guard let label = wordLabels[safe: index] else { continue }
            let active = time >= word.startTime && time <= word.endTime
            let color: Color
            if active {
                color = partitaResolveWordColor(text: word.text, theme: theme)
            } else if time > word.endTime {
                color = Color(css: theme.primaryColor)
            } else {
                color = Color(css: theme.secondaryColor)
            }
            label.textColor = color.uiColor
        }
    }

    private func updateGuideColors() {
        let activeColor = partitaResolveWordColor(text: chunk.displayWords.map { $0.text }.joined(separator: " "), theme: theme)
        let uiColor: UIColor
        switch status {
        case .active: uiColor = activeColor.uiColor
        case .passed: uiColor = UIColor(white: 1, alpha: 0.22)
        case .waiting: uiColor = UIColor(white: 1, alpha: 0.14)
        }
        guideLayers.forEach { $0.backgroundColor = uiColor.cgColor }
        guideLayers.forEach { $0.opacity = status == .waiting ? 0 : 1 }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        index >= 0 && index < count ? self[index] : nil
    }
}

// MARK: - 设置面板（对齐上游 settingsPanel：开关 + 0...180 双段滑杆）

private struct PartitaSettingsPanel: View {
    let binding: TuningBinding
    @State private var showGuideLines: Bool
    @State private var useSemanticLayout: Bool
    @State private var avoidOverlap: Bool
    @State private var staggerMin: Double
    @State private var staggerMax: Double

    init(binding: TuningBinding) {
        self.binding = binding
        let held = binding.get()
        let resolved = PartitaTuningResolver.resolve(held)
        _showGuideLines = State(initialValue: resolved.showGuideLines)
        _useSemanticLayout = State(initialValue: resolved.useSemanticLayout)
        _avoidOverlap = State(initialValue: resolved.avoidOverlap)
        _staggerMin = State(initialValue: resolved.staggerMin)
        _staggerMax = State(initialValue: resolved.staggerMax)
    }

    private func commit() {
        let orderedMin = min(staggerMin, staggerMax)
        let orderedMax = max(staggerMin, staggerMax)
        binding.patch([
            "showGuideLines": .bool(showGuideLines),
            "useSemanticLayout": .bool(useSemanticLayout),
            "avoidOverlap": .bool(avoidOverlap),
            "staggerMin": .number(orderedMin),
            "staggerMax": .number(orderedMax),
        ])
    }

    var body: some View {
        Form {
            Toggle("引导线", isOn: $showGuideLines.onChange { commit() })
            Toggle("语义排版", isOn: $useSemanticLayout.onChange { commit() })
            Toggle("防止重叠", isOn: $avoidOverlap.onChange { commit() })
            VStack(alignment: .leading) {
                Text("错落起始 \(Int(staggerMin))")
                Slider(value: $staggerMin, in: 0...180, onEditingChanged: { _ in commit() })
                Text("错落幅度 \(Int(staggerMax))")
                Slider(value: $staggerMax, in: 0...180, onEditingChanged: { _ in commit() })
            }
        }
    }
}
