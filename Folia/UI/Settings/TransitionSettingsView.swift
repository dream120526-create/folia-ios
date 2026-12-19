import SwiftUI

// MARK: - 歌曲过渡设置子页（对齐 Apple Music「歌曲过渡」）
// 总开关 + 样式单选（自动过渡 / 交叉渐入渐出）+ 交叉渐入渐出时长滑杆；
// 底部标注当前生效状态（使用中 / 已退回淡化 / 未启用）与退回说明。

public struct TransitionSettingsView: View {
    @EnvironmentObject private var playback: PlaybackBridge

    public init() {}

    public var body: some View {
        Form {
            Section {
                Toggle(FoliaStrings.transitionTitle, isOn: Binding(
                    get: { playback.transitionEnabled },
                    set: { playback.transitionEnabled = $0 }))
            }

            if playback.transitionEnabled {
                Section {
                    modeCard(.automix)
                    modeCard(.crossfade)
                }

                if playback.transitionMode == .crossfade {
                    Section(FoliaStrings.transitionDuration) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(FoliaStrings.transitionDuration)
                                Spacer()
                                Text(String(format: "%.1f s", playback.transitionDuration))
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { playback.transitionDuration },
                                    set: { playback.transitionDuration = $0 }),
                                in: 1...25, step: 0.5)
                        }
                    }
                }

                Section {
                    Text(statusText).foregroundStyle(statusColor)
                    Text(FoliaStrings.transitionAutomixNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(FoliaStrings.transitionTitle)
    }

    // MARK: 样式单选卡片

    @ViewBuilder
    private func modeCard(_ mode: TransitionMode) -> some View {
        let selected = playback.transitionMode == mode
        Button {
            playback.transitionMode = mode
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.title).font(.headline)
                    Text(mode.hint).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color(css: "#8B7CF6"))
                }
            }
        }
    }

    private var statusText: String {
        switch playback.transitionState {
        case .active: return FoliaStrings.transitionStatusActive
        case .fallback: return FoliaStrings.transitionStatusFallback
        case .inactive:
            return playback.transitionMode == .automix
                ? FoliaStrings.transitionModeAutomix
                : FoliaStrings.transitionStatusOff
        }
    }

    private var statusColor: Color {
        switch playback.transitionState {
        case .active: return .green
        case .fallback: return .orange
        case .inactive: return .secondary
        }
    }
}

extension TransitionMode {
    fileprivate var title: String {
        self == .automix ? FoliaStrings.transitionModeAutomix : FoliaStrings.transitionModeCrossfade
    }
    fileprivate var hint: String {
        self == .automix ? FoliaStrings.transitionModeAutomixHint : FoliaStrings.transitionModeCrossfadeHint
    }
}
