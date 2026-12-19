import SwiftUI

// MARK: - 播放页：全屏沉浸舞台 + 底部 chrome（自动隐藏对齐上游 usePlayerChrome 行为）

public struct PlayerView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge

    @State private var showQueue = false
    @State private var showStyle = false
    @State private var showSleep = false
    @State private var chromeVisible = true
    @State private var revealCount = 0
    @State private var idleTask: Task<Void, Never>?
    @State private var sleepMinutes = SettingsStore.shared.value(AppSettings.sleepTimerMinutes)

    public init() {}

    public var body: some View {
        ZStack {
            // 舞台本体（背景 + 视频背景 + 歌词动画 + 转场），内部自取数据
            PlayerStageView(onStageTap: { revealChrome() })

            VStack(spacing: 16) {
                topBar
                Spacer()
                ControlBar(
                    onOpenQueue: { showQueue = true },
                    onOpenStyle: { showStyle = true },
                    onOpenSleep: { showSleep = true })
            }
            .padding(20)
            .opacity(chromeVisible ? 1 : 0)
            .allowsHitTesting(chromeVisible)
            .animation(.easeInOut(duration: 0.25), value: chromeVisible)

            // UI 测试诊断：仅在测试进程（注入 hold 环境变量）可读，Release 构建不包含。
            #if DEBUG
            if ProcessInfo.processInfo.environment["FOLIA_UI_TEST_HOLD_REVEALED_CHROME"] == "1" {
                Text("c=\(chromeVisible ? 1 : 0) n=\(revealCount)")
                    .font(.system(size: 1))
                    .foregroundStyle(.white.opacity(0.02))
                    .accessibilityIdentifier("player-debug-state")
                    .allowsHitTesting(false)
            }
            #endif
        }
        .background(Color(css: "#0B0B10"))
        // SwiftUI 的 onTapGesture 在这层叠满 UIViewRepresentable 的舞台上报不到单击，
        // 用窗口级手势识别器兜底：点播放页任意位置唤回 chrome（不抢按钮/拖动）。
        .background(PlayerWindowTapCatcher(isActive: !chromeVisible, onTap: { revealChrome() }))
        // 与视频层的拖动手势并行识别单击；自动隐藏后仍可通过点舞台唤回关闭按钮。
        .simultaneousGesture(TapGesture().onEnded { revealChrome() })
        .onChange(of: playback.isPlaying) { isPlaying in
            if isPlaying { scheduleHide() } else { chromeVisible = true }
        }
        .sheet(isPresented: $showQueue) {
            QueuePanel(onClose: { showQueue = false })
                .environmentObject(playback)
        }
        .sheet(isPresented: $showStyle) {
            StylePicker()
        }
        .sheet(isPresented: $showSleep) {
            SleepTimerControl(minutes: $sleepMinutes) { minutes in
                SettingsStore.shared.set(AppSettings.sleepTimerMinutes, minutes)
            }
        }
        .onAppear { scheduleHide() }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack {
            Button {
                nav.closePlayer()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭播放页")
            .accessibilityIdentifier("player-close")

            VStack(alignment: .leading, spacing: 2) {
                Text(playback.currentSong?.title ?? FoliaStrings.none)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityIdentifier("player-title")
                Text(playback.currentSong.map { FoliaFormatters.songSubtitle($0) } ?? FoliaStrings.unknownArtist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 18))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 自动隐藏

    private func revealChrome() {
        revealCount += 1
        chromeVisible = true
        // UI 测试环境里 XCTest 每次点击后的 idle 等待本身超过 4 秒，若唤回后立刻重新计时，
        // 测试还没点到关闭按钮 chrome 又已淡出。该环境变量只在 UI 测试进程里注入，
        // 业务环境仍按上游语义在唤回后重新计时（4 秒）。
        // 先取消此前已排队的隐藏任务：hold 模式下不重建计时器，旧任务仍会在 4 秒后把 chrome 隐藏。
        idleTask?.cancel()
        if ProcessInfo.processInfo.environment["FOLIA_UI_TEST_HOLD_REVEALED_CHROME"] != "1" {
            scheduleHide()
        }
    }

    private func scheduleHide() {
        idleTask?.cancel()
        guard playback.isPlaying else { return }
        idleTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled {
                chromeVisible = false
            }
        }
    }
}
