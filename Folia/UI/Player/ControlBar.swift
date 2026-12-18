import SwiftUI

// MARK: - 播放页底部控制条
// 播放/暂停/上下曲/进度条/音量/倍速/循环/shuffle/队列/歌词样式/睡眠定时/音质

public struct ControlBar: View {
    @EnvironmentObject private var playback: PlaybackBridge

    let onOpenQueue: () -> Void
    let onOpenStyle: () -> Void
    let onOpenSleep: () -> Void

    private let ratePresets: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    public init(onOpenQueue: @escaping () -> Void,
                onOpenStyle: @escaping () -> Void,
                onOpenSleep: @escaping () -> Void) {
        self.onOpenQueue = onOpenQueue
        self.onOpenStyle = onOpenStyle
        self.onOpenSleep = onOpenSleep
    }

    public var body: some View {
        VStack(spacing: 14) {
            progressRow
            transportRow
            utilityRow
        }
        .padding(16)
        .foliaGlass(tier: .thin, cornerRadius: 20)
    }

    // MARK: 进度条

    private var progressRow: some View {
        let duration = max(playback.snapshot.durationSec, 0)
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { playback.snapshot.positionSec },
                                  set: { playback.seek(to: $0) }),
                   in: 0...max(duration, 1),
                   onEditingChanged: { editing in
                       if !editing { playback.seek(to: playback.snapshot.positionSec) }
                   })
            .tint(Color(css: "#8B7CF6"))

            HStack {
                Text(FoliaFormatters.clock(playback.snapshot.positionSec))
                Spacer()
                Text(FoliaFormatters.clock(duration))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: 运输控制

    private var transportRow: some View {
        HStack(spacing: 18) {
            ChromeButton("shuffle", isOn: playback.shuffleEnabled) {
                playback.shuffleEnabled.toggle()
            }
            ChromeButton("previous.fill") { playback.previous() }
            ChromeButton(playback.isPlaying ? "pause.fill" : "play.fill", size: .large) {
                playback.togglePlayPause()
            }
            ChromeButton("next.fill") { playback.next() }
            ChromeButton(repeatIcon, isOn: playback.repeatMode != .off) {
                cycleRepeat()
            }
        }
    }

    private var repeatIcon: String {
        switch playback.repeatMode {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    private func cycleRepeat() {
        switch playback.repeatMode {
        case .off: playback.repeatMode = .all
        case .all: playback.repeatMode = .one
        case .one: playback.repeatMode = .off
        }
    }

    // MARK: 工具行：音量 / 倍速 / 音质 / 样式 / 定时 / 队列

    private var utilityRow: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(playback.volume) },
                                  set: { playback.volume = Float($0) }))
            .tint(Color(css: "#8B7CF6"))
            .frame(maxWidth: 120)

            rateMenu
            qualityMenu
            outputRoute
            ChromeButton("textformat.size") { onOpenStyle() }
            ChromeButton("moon.zzz") { onOpenSleep() }
            ChromeButton("list.bullet") { onOpenQueue() }
        }
    }

    private var outputRoute: some View {
        HStack(spacing: 6) {
            RoutePickerView()
                .frame(width: 32, height: 32)
            if let name = currentRouteDisplayName() {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var rateMenu: some View {
        Menu {
            ForEach(ratePresets, id: \.self) { rate in
                Button {
                    playback.rate = rate
                } label: {
                    if playback.rate == rate {
                        Label(FoliaFormatters.rateLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(FoliaFormatters.rateLabel(rate))
                    }
                }
            }
        } label: {
            Text(FoliaFormatters.rateLabel(playback.rate))
                .font(.caption)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .foliaGlass(tier: .thin, cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private var qualityMenu: some View {
        Menu {
            ForEach(AudioQuality.allCases, id: \.self) { quality in
                Button {
                    playback.preferredQuality = quality
                } label: {
                    if playback.preferredQuality == quality {
                        Label(quality.label, systemImage: "checkmark")
                    } else {
                        Text(quality.label)
                    }
                }
            }
        } label: {
            Text(playback.preferredQuality.label)
                .font(.caption)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .foliaGlass(tier: .thin, cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }
}
