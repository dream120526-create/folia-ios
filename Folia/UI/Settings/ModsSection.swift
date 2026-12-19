import SwiftUI
import Combine

// MARK: - 模组管理：zip 安装 / 开关 / 删除 / Node 豁免原因 / 社区模组开关

@MainActor
final class ModsSectionModel: ObservableObject {
    @Published var mods: [InstalledMod] = []
    @Published var errorMessage: String?

    private let env = AppEnvironment.shared
    private var cancellable: AnyCancellable?
    private var readyCancellable: AnyCancellable?

    private var runtime: ModRuntimeProviding? { env.modRuntime }

    /// Bootstrap 晚于视图初始化时，在 onAppear 重新绑定模组运行时；尚未就绪则监听 env.ready 后补绑。
    func attach() {
        guard let runtime else {
            guard readyCancellable == nil else { return }
            readyCancellable = env.$ready
                .filter { $0 }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.readyCancellable = nil
                    self?.attach()
                }
            return
        }
        mods = runtime.mods
        cancellable = runtime.modsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] installed in self?.mods = installed }
    }

    func install(zipURL: URL) {
        Task {
            do {
                _ = try await runtime?.install(zipURL: zipURL)
                errorMessage = nil
            } catch {
                errorMessage = HomeViewModel.message(for: error)
            }
        }
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        runtime?.setEnabled(id, enabled)
    }

    func uninstall(_ id: String) {
        do { try runtime?.uninstall(id) } catch { errorMessage = HomeViewModel.message(for: error) }
    }
}

public struct ModsSection: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: ModsSectionModel
    @State private var showPicker = false

    public init() {
        _model = StateObject(wrappedValue: ModsSectionModel())
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle(FoliaStrings.modsEnabled,
                   isOn: SettingsStore.shared.binding(AppSettings.modsEnabled))

            Toggle(FoliaStrings.communityMods,
                   isOn: SettingsStore.shared.binding(AppSettings.communityModsEnabled))

            Button {
                showPicker = true
            } label: {
                Label(FoliaStrings.modInstall, systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)

            if let errorMessage = model.errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            if model.mods.isEmpty {
                StateView(.empty(title: FoliaStrings.modEmpty, subtitle: nil,
                                 systemImage: "puzzlepiece"))
                    .frame(maxHeight: 180)
            } else {
                ForEach(model.mods) { mod in
                    ModRow(mod: mod,
                           onToggle: { model.setEnabled(mod.id, $0) },
                           onUninstall: { model.uninstall(mod.id) })
                }
            }
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(kind: .archive, allowsMultiple: false) { urls in
                guard let url = urls.first else { return }
                model.install(zipURL: url)
            }
        }
        .onAppear { model.attach() }
    }
}

private struct ModRow: View {
    let mod: InstalledMod
    let onToggle: (Bool) -> Void
    let onUninstall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(mod.manifest.name).font(.headline)
                    Text("\(mod.manifest.version)\(mod.manifest.author.map { " · \($0)" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { mod.enabled }, set: onToggle))
                    .labelsHidden()
            }

            if let reason = mod.unsupportedReason {
                Text("\(FoliaStrings.modUnsupportedReason)：\(reason)")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button(role: .destructive) {
                onUninstall()
            } label: {
                Label(FoliaStrings.modUninstall, systemImage: "trash")
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .foliaGlass(tier: .thin, cornerRadius: 14)
    }
}
