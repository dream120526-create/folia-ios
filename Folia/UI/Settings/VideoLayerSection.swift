import SwiftUI

// MARK: - 播放页视频背景：启用 / 本地视频导入 / 全局·按歌曲 / 显示区域调整

public struct VideoLayerSection: View {
    @State private var showPicker = false
    @State private var showFrameEditor = false
    @State private var errorMessage: String?

    public init() {}

    private var config: VideoLayerConfig {
        SettingsStore.shared.value(AppSettings.videoLayerGlobal)
    }

    public var body: some View {
        VStack(spacing: 14) {
            Toggle(FoliaStrings.videoLayerEnabled,
                   isOn: Binding(get: { config.enabled },
                                 set: { enabled in
                                     update { $0.enabled = enabled }
                                 }))

            HStack {
                Text("视频文件")
                Spacer()
                Text(config.videoPath ?? FoliaStrings.none)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button { showPicker = true } label: {
                    Label(FoliaStrings.videoLayerPick, systemImage: "film")
                }
                .buttonStyle(.bordered)

                if config.videoPath != nil {
                    Button(role: .destructive) {
                        update { $0.videoPath = nil }
                    } label: {
                        Label(FoliaStrings.videoLayerClear, systemImage: "xmark")
                    }
                    .buttonStyle(.plain)
                }

                Button { showFrameEditor = true } label: {
                    Label(FoliaStrings.adjustFrame, systemImage: "move.and.resize")
                }
                .buttonStyle(.bordered)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Text("不静音")
                Spacer()
                Toggle("", isOn: Binding(get: { !config.muted },
                                         set: { unmuted in
                                             update { $0.muted = !unmuted }
                                         }))
                    .labelsHidden()
            }
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(kind: .video, allowsMultiple: false) { urls in
                guard let url = urls.first else { return }
                importVideo(url: url)
            }
        }
        .sheet(isPresented: $showFrameEditor) {
            FrameEditor(config: config, onApply: { newConfig in
                SettingsStore.shared.set(AppSettings.videoLayerGlobal, newConfig)
            })
        }
    }

    private func update(_ mutate: (inout VideoLayerConfig) -> Void) {
        var config = self.config
        mutate(&config)
        SettingsStore.shared.set(AppSettings.videoLayerGlobal, config)
    }

    private func importVideo(url: URL) {
        let destination = AppPaths.videoLayers.appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            errorMessage = nil
            update { $0.videoPath = destination.lastPathComponent }
        } catch {
            errorMessage = FoliaStrings.videoLayerImportFailed
        }
    }
}

/// 显示区域调整：中心偏移 / 缩放 / 旋转（对齐 VideoLayerFrame 契约；舞台层拖动缩放另算）
private struct FrameEditor: View {
    let config: VideoLayerConfig
    let onApply: (VideoLayerConfig) -> Void

    @State private var centerX: Double
    @State private var centerY: Double
    @State private var scale: Double
    @State private var rotation: Double

    init(config: VideoLayerConfig, onApply: @escaping (VideoLayerConfig) -> Void) {
        self.config = config
        self.onApply = onApply
        _centerX = State(initialValue: config.frame.centerX)
        _centerY = State(initialValue: config.frame.centerY)
        _scale = State(initialValue: config.frame.scale)
        _rotation = State(initialValue: config.frame.rotation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(FoliaStrings.adjustFrame).font(.headline)

            slider("水平偏移", value: $centerX, in: -1...1)
            slider("垂直偏移", value: $centerY, in: -1...1)
            slider("缩放", value: $scale, in: 0.5...2)
            slider("旋转", value: $rotation, in: -.pi...(.pi))

            HStack {
                Button("复位") {
                    centerX = 0; centerY = 0; scale = 1; rotation = 0
                }
                Spacer()
                Button(FoliaStrings.done) {
                    var next = config
                    next.frame = VideoLayerFrame(centerX: centerX, centerY: centerY,
                                                 scale: scale, rotation: rotation)
                    onApply(next)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .foliaGlass(tier: .thin, cornerRadius: 20)
    }

    private func slider(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Slider(value: value, in: range)
        }
    }
}
