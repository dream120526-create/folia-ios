import SwiftUI
import Combine

// MARK: - 命令面板（对齐上游命令系统简化入口：切样式 / 切音源 / 播放控制 / 模组命令）

struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let keywords: [String]
    let run: () -> Void
}

@MainActor
final class CommandPaletteModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var commands: [PaletteCommand] = []

    private let playback: PlaybackBridge
    private let env: AppEnvironment
    private var cancellables = Set<AnyCancellable>()

    init(playback: PlaybackBridge, env: AppEnvironment) {
        self.playback = playback
        self.env = env
        buildCommands()
        // 环境晚就绪（模组运行时/音源装配在 init 之后）时重建命令表，避免命令面板只捕获到一份空快照。
        env.$ready
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
    }

    /// 重新收集命令（面板再次出现、或 env 就绪后调用）。
    func rebuild() {
        buildCommands()
    }

    private func buildCommands() {
        var list: [PaletteCommand] = []

        // 播放控制
        list.append(PaletteCommand(id: "play-toggle", title: FoliaStrings.play,
                                   keywords: ["play", "pause", "播放", "暂停"]) {
            self.playback.togglePlayPause()
        })
        list.append(PaletteCommand(id: "next", title: "下一首",
                                   keywords: ["next", "下一首", "切歌"]) {
            self.playback.next()
        })
        list.append(PaletteCommand(id: "previous", title: "上一首",
                                   keywords: ["previous", "上一首"]) {
            self.playback.previous()
        })

        // 歌词样式切换（内置六套 + 模组样式，统一用 styleID）
        let registry = VisualizerRegistry.shared
        for styleID in registry.allStyleIDs {
            let name = registry.renderer(forStyle: styleID)?.styleDisplayName ?? styleID
            list.append(PaletteCommand(id: "style-\(styleID)",
                                       title: "样式：\(name)",
                                       keywords: ["visualizer", "style", "歌词", styleID]) {
                SettingsStore.shared.set(AppSettings.visualizerMode, styleID)
            })
        }

        // 音源切换
        for source in self.env.sources.sources {
            list.append(PaletteCommand(id: "source-\(source.id)",
                                       title: "音源：\(source.displayName)",
                                       keywords: ["source", "音源", source.id]) {
                SettingsStore.shared.set(AppSettings.activeSourceId, source.id)
                // 真正切到该音源：启用集合收敛为它，搜索 / 首页 / 曲库 / 解析立即只走这个音源。
                self.env.sources.enabledIds = [source.id]
            })
        }

        // 模组注册命令：向下转型到 ModRuntime 调 executeCommand；未注册/未激活由运行时静默忽略。
        for command in self.env.modRuntime?.modCommands() ?? [] {
            let commandID = command.id
            list.append(PaletteCommand(id: commandID, title: command.title,
                                       keywords: command.keywords) {
                if let executor = self.env.modRuntime as? ModRuntime {
                    executor.executeCommand(commandID: commandID)
                }
            })
        }

        commands = list
    }

    var filtered: [PaletteCommand] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return commands }
        return commands.filter { command in
            command.title.lowercased().contains(q)
            || command.keywords.contains { $0.lowercased().contains(q) }
        }
    }
}

public struct CommandPaletteView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: CommandPaletteModel

    public init(playback: PlaybackBridge, env: AppEnvironment) {
        _model = StateObject(wrappedValue: CommandPaletteModel(playback: playback, env: env))
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索命令…", text: $model.query)
                    .textFieldStyle(.plain)
                    .submitLabel(.done)
                Button {
                    nav.closePalette()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .foliaGlass(tier: .thin, cornerRadius: 14)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.filtered) { command in
                        Button {
                            command.run()
                            nav.closePalette()
                        } label: {
                            HStack {
                                Text(command.title)
                                Spacer()
                                if !command.keywords.isEmpty {
                                    Text(command.keywords.joined(separator: " "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(14)
                            .foliaGlass(tier: .thin, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }

                    if model.filtered.isEmpty {
                        StateView(.empty(title: FoliaStrings.noResults, subtitle: nil,
                                         systemImage: "command"))
                            .frame(maxHeight: 160)
                    }
                }
                .padding(20)
            }
        }
        .onAppear {
            model.query = ""
            model.rebuild()
        }
    }
}
