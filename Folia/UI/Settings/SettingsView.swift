import SwiftUI
import Combine

// MARK: - 设置页（对齐上游 settings 各 store 字段；分组见任务书第 5 条）

public struct SettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var playback: PlaybackBridge
    @State private var showAbout = false

    public var body: some View {
        Form {
            appearanceSection
            sourcesSection
            playbackSection
            Section(FoliaStrings.groupEqualizer) { EqSection() }
            Section(FoliaStrings.groupCache) { CacheSection() }
            outputSection
            lyricsSection
            Section(FoliaStrings.groupVideoLayer) { VideoLayerSection() }
            Section(FoliaStrings.groupMods) { ModsSection() }
            Section(FoliaStrings.groupSync) { SyncSection() }
            Section(FoliaStrings.groupAbout) {
                aboutRow
                NavigationLink("播放诊断日志") { PlaybackDiagnosticsView() }
            }
        }
        .navigationTitle(FoliaStrings.settings)
        .sheet(isPresented: $showAbout) { AboutView() }
    }

    // MARK: 外观与主题

    private var appearanceSection: some View {
        Section(FoliaStrings.groupAppearance) {
            Toggle(FoliaStrings.daylightMode,
                   isOn: SettingsStore.shared.binding(AppSettings.daylightTheme))
            Toggle(FoliaStrings.reduceMotion,
                   isOn: SettingsStore.shared.binding(AppSettings.reduceMotion))

            TextField(FoliaStrings.aiThemeEndpoint,
                      text: SettingsStore.shared.binding(AppSettings.aiThemeEndpoint))
                .keyboardType(.URL)
                .autocapitalization(.none)

            Button {
                SettingsStore.shared.set(AppSettings.themeOverride, Theme?.none)
            } label: {
                Text("恢复默认主题")
            }
        }
    }

    // MARK: 音源管理

    private var sourcesSection: some View {
        Section(FoliaStrings.groupSources) {
            ForEach(env.sources.sources, id: \.id) { source in
                SourceRow(source: source)
            }
        }
    }

    // MARK: 播放与音质

    private var playbackSection: some View {
        Section(FoliaStrings.groupPlayback) {
            Picker(FoliaStrings.quality, selection: Binding(
                get: { playback.preferredQuality },
                set: { playback.preferredQuality = $0 })) {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    Text(quality.label).tag(quality)
                }
            }

            NavigationLink {
                TransitionSettingsView()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(FoliaStrings.transitionTitle)
                    Text(playback.transitionSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink(FoliaStrings.sleepTimer) {
                SleepTimerSettingsView()
            }
        }
    }

    // MARK: 输出设备

    private var outputSection: some View {
        Section(FoliaStrings.routeOutput) {
            HStack {
                Text(currentRouteDisplayName() ?? FoliaStrings.none)
                Spacer()
                RoutePickerView()
                    .frame(width: 36, height: 36)
            }
        }
    }

    // MARK: 歌词

    private var lyricsSection: some View {
        Section(FoliaStrings.groupLyrics) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(FoliaStrings.lyricOffset)
                    Spacer()
                    Text(String(format: "%+.1f s",
                                SettingsStore.shared.value(AppSettings.lyricOffsetSec)))
                        .foregroundStyle(.secondary)
                }
                Slider(value: SettingsStore.shared.binding(AppSettings.lyricOffsetSec),
                       in: -10...10, step: 0.1)
            }

            Toggle(FoliaStrings.showTranslation,
                   isOn: SettingsStore.shared.binding(AppSettings.showTranslation))
            Toggle(FoliaStrings.showRomanization,
                   isOn: SettingsStore.shared.binding(AppSettings.showRomanization))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(FoliaStrings.lyricsFontScale)
                    Spacer()
                    Text(String(format: "%.0f%%",
                                SettingsStore.shared.value(AppSettings.lyricsFontScale) * 100))
                        .foregroundStyle(.secondary)
                }
                Slider(value: SettingsStore.shared.binding(AppSettings.lyricsFontScale),
                       in: 0.7...1.5, step: 0.05)
            }
        }
    }

    // MARK: 关于入口

    private var aboutRow: some View {
        Button {
            showAbout = true
        } label: {
            HStack {
                Text(FoliaStrings.about)
                Spacer()
                Text(FoliaStrings.upstreamName).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 音源行

private struct SourceRow: View {
    let source: AudioSource
    @EnvironmentObject private var env: AppEnvironment
    @State private var showLogin = false
    @State private var account: UserAccount?

    private var isEnabled: Bool {
        env.sources.enabledIds.contains(source.id)
    }

    private var statusText: String {
        if let account { return "\(FoliaStrings.signedIn)：\(account.nickname)" }
        switch source.availability {
        case .ready: return FoliaStrings.signedOut
        case .needsConfiguration(let hint): return hint
        case .unavailable(let hint): return hint
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SourceMarkBadge(glyph: source.markGlyph, colorHex: source.markColorHex, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.displayName).font(.headline)
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !isEnabled {
                    SourceDisabledBadge()
                }
                Toggle("", isOn: Binding(get: { isEnabled }, set: { toggle($0) }))
                    .labelsHidden()
            }

            if !source.authMethods.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        showLogin = true
                    } label: {
                        Label(account == nil ? FoliaStrings.login : FoliaStrings.relogin,
                              systemImage: account == nil ? "person.badge.key" : "person.crop.circle.badge.plus")
                    }
                    .buttonStyle(.bordered)

                    if account != nil {
                        Button(role: .destructive) {
                            Task {
                                await source.logout()
                                account = nil
                            }
                        } label: {
                            Label(FoliaStrings.logout, systemImage: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .foliaGlass(tier: .thin, cornerRadius: 14)
        .sheet(isPresented: $showLogin, onDismiss: {
            account = source.currentAccount
            if account != nil { env.sources.enable(source.id) }
        }) {
            SourceLoginSheet(source: source)
        }
        .onAppear { account = source.currentAccount }
    }

    private func toggle(_ enabled: Bool) {
        if enabled {
            env.sources.enabledIds.insert(source.id)
        } else {
            env.sources.enabledIds.remove(source.id)
        }
    }
}

// MARK: - 睡眠定时设置

private struct SleepTimerSettingsView: View {
    @State private var minutes = SettingsStore.shared.value(AppSettings.sleepTimerMinutes)

    private let presets: [(Int, String)] = [
        (0, FoliaStrings.cancel),
        (15, "15 分钟"),
        (30, "30 分钟"),
        (45, "45 分钟"),
        (60, "1 小时"),
        (90, "1.5 小时"),
    ]

    var body: some View {
        List {
            ForEach(presets, id: \.0) { preset in
                Button {
                    minutes = preset.0
                    SettingsStore.shared.set(AppSettings.sleepTimerMinutes, preset.0)
                } label: {
                    HStack {
                        Text(preset.1)
                        Spacer()
                        if minutes == preset.0 {
                            Image(systemName: "checkmark").foregroundStyle(Color(css: "#8B7CF6"))
                        }
                    }
                }
            }
        }
        .navigationTitle(FoliaStrings.sleepTimer)
    }
}
