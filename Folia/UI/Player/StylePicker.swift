import SwiftUI

// MARK: - 歌词样式切换器：内置六套（浮名/流光/心象/云阶/镜台/时计）+ 注册表模组样式
// 选中样式写 AppSettings.visualizerMode（String = styleID）；调参行经 renderer(forStyle:) 解析。

public struct StylePicker: View {
    @ObservedObject private var registry = VisualizerRegistry.shared
    @State private var styleID: String

    public init() {
        _styleID = State(initialValue: Self.storedStyleID())
    }

    static func storedStyleID() -> String {
        SettingsStore.shared.value(AppSettings.visualizerMode)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(FoliaStrings.lyricsStyle)
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(entries, id: \.id) { entry in
                        styleChip(entry)
                    }
                }
            }

            tuningPanel
        }
        .padding(20)
    }

    /// 内置六套在前，模组样式按 styleID 排序在后。
    private var entries: [StyleEntry] {
        let builtIn = VisualizerMode.allCases.map { StyleEntry(id: $0.rawValue, name: $0.displayName) }
        let mods = registry.modRenderers.values.map { StyleEntry(id: $0.styleID, name: $0.styleDisplayName) }
        return builtIn + mods.sorted { $0.id < $1.id }
    }

    private func styleChip(_ entry: StyleEntry) -> some View {
        let selected = styleID == entry.id
        return Button {
            styleID = entry.id
            SettingsStore.shared.set(AppSettings.visualizerMode, entry.id)
        } label: {
            Text(entry.name)
                .font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    selected ? Color(css: "#8B7CF6") : Color.white.opacity(0.08),
                    in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var tuningPanel: some View {
        let renderer = registry.renderer(forStyle: styleID)
        let store = VisualizerTuningStore.shared
        let binding = TuningBinding(
            get: { store.tuning(forStyle: styleID, defaults: renderer?.defaultTuning ?? [:]) },
            patch: { store.patch($0, forStyle: styleID) },
            reset: { store.reset(styleID: styleID) })

        if let panel = renderer?.makeSettingsPanel(tuning: binding) {
            panel
        } else {
            Text("该样式没有可调参数")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct StyleEntry: Identifiable {
    let id: String
    let name: String
}
