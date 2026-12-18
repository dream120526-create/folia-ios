import SwiftUI

// MARK: - 音源登录表单（按 AuthMethod 驱动三种 UI：扫码 / 账号密码 / Cookie）

public struct SourceLoginSheet: View {
    private let source: AudioSource
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var serverURL = SettingsStore.shared.value(AppSettings.navidromeServerURL)
    @State private var cookie = ""
    @State private var qrSession: QRLoginSession?
    @State private var qrPayload: String?
    @State private var stateText: String?
    @State private var busy = false
    @State private var error: String?

    public init(source: AudioSource) {
        self.source = source
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(source.displayName)
                    .font(.title2.bold())

                if let method = source.authMethods.first {
                    switch method {
                    case .qrCode: qrContent
                    case .credentials, .serverURL: passwordForm(method: method)
                    case .webCookie: cookieForm
                    }
                } else {
                    Text(FoliaStrings.notConfigured)
                        .foregroundStyle(.secondary)
                }

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .foliaGlass(tier: .thin, cornerRadius: 20)
        .onDisappear { qrSession?.cancel() }
    }

    // MARK: 扫码

    private var qrContent: some View {
        VStack(spacing: 14) {
            if let payload = qrPayload {
                QRCodeView(payload: payload)
                    .frame(width: 220, height: 220)
                    .padding(16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ProgressView()
                    .frame(width: 220, height: 220)
            }
            Text(stateText ?? FoliaStrings.qrWaiting)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .onAppear { startQR() }
    }

    private func startQR() {
        Task {
            do {
                let session = try await source.startQRLogin()
                qrSession = session
                qrPayload = session.qrPayload
                while !Task.isCancelled {
                    let state = try await session.poll()
                    switch state {
                    case .waiting: stateText = FoliaStrings.qrWaiting
                    case .scanned: stateText = FoliaStrings.qrScanned
                    case .confirmed:
                        stateText = FoliaStrings.done
                        dismiss()
                        return
                    case .expired:
                        stateText = FoliaStrings.qrExpired
                        return
                    }
                }
            } catch {
                self.error = HomeViewModel.message(for: error)
            }
        }
    }

    // MARK: 账号密码

    private func passwordForm(method: AuthMethod) -> some View {
        VStack(spacing: 12) {
            if method == .serverURL {
                TextField(FoliaStrings.serverURL, text: $serverURL)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
            }
            TextField(FoliaStrings.username, text: $username)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
            SecureField(FoliaStrings.password, text: $password)
                .textFieldStyle(.roundedBorder)

            Button {
                submitPassword()
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(FoliaStrings.login)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
        }
    }

    private func submitPassword() {
        busy = true
        error = nil
        Task {
            do {
                _ = try await source.login(username: username, password: password,
                                           serverURL: serverURL.isEmpty ? nil : serverURL)
                SettingsStore.shared.set(AppSettings.navidromeServerURL, serverURL)
                dismiss()
            } catch {
                self.error = HomeViewModel.message(for: error)
            }
            busy = false
        }
    }

    // MARK: Cookie

    private var cookieForm: some View {
        VStack(spacing: 12) {
            TextEditor(text: $cookie)
                .frame(minHeight: 120)
                .textFieldStyle(.roundedBorder)
            Button {
                submitCookie()
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(FoliaStrings.login)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
        }
    }

    private func submitCookie() {
        busy = true
        error = nil
        Task {
            do {
                _ = try await source.login(cookie: cookie)
                dismiss()
            } catch {
                self.error = HomeViewModel.message(for: error)
            }
            busy = false
        }
    }
}
