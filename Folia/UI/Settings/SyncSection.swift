import SwiftUI
import Combine

// MARK: - 同步：服务器地址 + Token、连接状态、立即同步、断开连接

@MainActor
final class SyncSectionModel: ObservableObject {
    @Published var status: SyncStatus = SyncStatus()

    private let env = AppEnvironment.shared
    private var cancellable: AnyCancellable?
    private var readyCancellable: AnyCancellable?

    private var sync: SyncServiceProviding? { env.sync }

    /// Bootstrap 晚于视图初始化时，在 onAppear 重新绑定同步服务；尚未就绪则监听 env.ready 后补绑。
    func attach() {
        guard let sync else {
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
        status = sync.status
        cancellable = sync.statusPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newStatus in self?.status = newStatus }
    }

    func save(url: String, token: String) {
        // token 只落 Keychain（configure 内 Keychain.set），绝不写 UserDefaults 明文键。
        SettingsStore.shared.set(AppSettings.syncServerURL, url)
        sync?.configure(serverURL: url, token: token)
    }

    func syncNow() {
        Task { await sync?.syncNow() }
    }

    func disconnect() {
        SettingsStore.shared.reset(AppSettings.syncServerURL)
        Keychain.delete("sync.token")
        sync?.disconnect()
    }
}

public struct SyncSection: View {
    @StateObject private var model: SyncSectionModel
    @State private var serverURL = SettingsStore.shared.value(AppSettings.syncServerURL)
    @State private var token = Keychain.get("sync.token") ?? ""

    public init() {
        _model = StateObject(wrappedValue: SyncSectionModel())
    }

    public var body: some View {
        VStack(spacing: 12) {
            TextField(FoliaStrings.syncServerURL, text: $serverURL)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.URL)
                .autocapitalization(.none)
            SecureField(FoliaStrings.syncToken, text: $token)
                .textFieldStyle(.roundedBorder)

            HStack {
                Circle()
                    .fill(model.status.connected ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(model.status.connected ? FoliaStrings.syncStatusConnected : FoliaStrings.syncStatusOffline)
                    .font(.subheadline)
                Spacer()
                if let last = model.status.lastSyncAt {
                    Text("\(FoliaStrings.syncLastSync)：\(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = model.status.message, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                Button {
                    model.save(url: serverURL, token: token)
                    model.syncNow()
                } label: {
                    Label(FoliaStrings.syncNow, systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)

                Button(role: .destructive) {
                    model.disconnect()
                    serverURL = ""
                    token = ""
                } label: {
                    Label(FoliaStrings.syncDisconnect, systemImage: "bolt.slash")
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { model.attach() }
    }
}
