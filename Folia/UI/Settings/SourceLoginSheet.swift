import SwiftUI
import WebKit

// MARK: - 音源登录表单（扫码 / 账号密码 / 网页 Cookie；多方式 Picker 切换）

public struct SourceLoginSheet: View {
    private let source: AudioSource
    @Environment(\.dismiss) private var dismiss

    @State private var method: AuthMethod?
    @State private var username = ""
    @State private var password = ""
    @State private var serverURL = SettingsStore.shared.value(AppSettings.navidromeServerURL)
    @State private var cookie = ""
    @State private var qrSession: QRLoginSession?
    @State private var qrPayload: String?
    @State private var stateText: String?
    @State private var busy = false
    @State private var error: String?
    @State private var webProgress: Double = 0
    @State private var qrTask: Task<Void, Never>?
    @State private var prepareTask: Task<Void, Never>?
    @State private var actionTask: Task<Void, Never>?

    public init(source: AudioSource) {
        self.source = source
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(source.displayName)
                    .font(.title2.bold())

                if source.authMethods.count > 1, let selected = method {
                    Picker(FoliaStrings.loginMethod, selection: Binding(
                        get: { selected },
                        set: { method = $0; resetFlow() })) {
                        ForEach(source.authMethods, id: \.self) { m in
                            Text(title(for: m)).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                content

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .foliaGlass(tier: .thin, cornerRadius: 20)
        .onAppear { if method == nil { method = source.authMethods.first } }
        .onDisappear {
            qrTask?.cancel()
            qrTask = nil
            prepareTask?.cancel()
            prepareTask = nil
            actionTask?.cancel()
            actionTask = nil
            qrSession?.cancel()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch method {
        case .qrCode: qrContent
        case .credentials, .serverURL: passwordForm(method: method)
        case .webCookie: webContent
        case nil: Text(FoliaStrings.notConfigured)
            .foregroundStyle(.secondary)
        }
    }

    private func title(for method: AuthMethod) -> String {
        switch method {
        case .qrCode: return "扫码"
        case .credentials: return FoliaStrings.username
        case .serverURL: return FoliaStrings.serverURL
        case .webCookie: return FoliaStrings.cookie
        }
    }

    // MARK: 扫码

    private var qrContent: some View {
        VStack(spacing: 14) {
            Group {
                if let payload = qrPayload, let image = QRCodeView.image(fromDataURL: payload) {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                } else if let payload = qrPayload {
                    QRCodeView(payload: payload)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 220, height: 220)
            .clipped()
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(stateText ?? FoliaStrings.qrWaiting)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if stateText == FoliaStrings.qrExpired {
                Button { startQR() } label: {
                    Label(FoliaStrings.refreshQR, systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .onAppear { startQR() }
    }

    private func startQR() {
        qrTask?.cancel()
        qrSession?.cancel()
        stateText = FoliaStrings.qrWaiting
        error = nil
        qrTask = Task {
            do {
                let session = try await source.startQRLogin()
                if Task.isCancelled { session.cancel(); return }
                qrSession = session
                qrPayload = session.qrPayload
                while !Task.isCancelled {
                    let state = try await session.poll()
                    if Task.isCancelled { return }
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
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
            } catch {
                if !Task.isCancelled { self.error = HomeViewModel.message(for: error) }
            }
        }
    }

    // MARK: 账号密码

    private func passwordForm(method: AuthMethod? = nil) -> some View {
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
        actionTask?.cancel()
        actionTask = Task {
            do {
                _ = try await source.login(username: username, password: password,
                                           serverURL: serverURL.isEmpty ? nil : serverURL)
                guard !Task.isCancelled else { return }
                SettingsStore.shared.set(AppSettings.navidromeServerURL, serverURL)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = HomeViewModel.message(for: error)
            }
            if !Task.isCancelled { busy = false }
        }
    }

    // MARK: 网页登录（WKWebView + Cookie 粘贴兜底）

    /// 只有 Apple Music / YouTube Music / Spotify 的网页方式走内置 WKWebView；
    /// QQ/酷狗的网页方式仅是粘贴 Cookie 表单，不加载 WebView（QQ 的 qrPayload 是 data: PNG，无法作页面加载）。
    private var usesEmbeddedWebLogin: Bool {
        source.id == "appleMusic" || source.id == "ytm" || source.id == "spotify"
    }

    private var webContent: some View {
        VStack(spacing: 12) {
            if usesEmbeddedWebLogin {
                LoginWebView(session: qrSession, sourceID: source.id,
                             progress: $webProgress, error: $error,
                             onComplete: { dismiss() })
                    .frame(minHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if webProgress < 1 {
                    ProgressView(value: webProgress)
                }

                if qrSession == nil, error != nil {
                    Button {
                        error = nil
                        prepareWebSession()
                    } label: {
                        Label(FoliaStrings.refreshQR, systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }

                HStack {
                    Button(FoliaStrings.cancel) { dismiss() }
                    Spacer()
                    Button(FoliaStrings.done) { finishWebLogin() }
                        .disabled(source.id == "spotify")
                }

                DisclosureGroup(FoliaStrings.pasteCookie) { cookieEditor }
            } else {
                cookieEditor
            }
        }
        .onAppear { if usesEmbeddedWebLogin { prepareWebSession() } }
    }

    private var cookieEditor: some View {
        VStack(spacing: 10) {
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

    private func prepareWebSession() {
        guard qrSession == nil else { return }
        prepareTask?.cancel()
        prepareTask = Task {
            do {
                let session = try await source.startQRLogin()
                // 切方式/关闭时已取消：丢弃并作废会话，避免把旧会话写回新流程。
                guard !Task.isCancelled else { session.cancel(); return }
                qrSession = session
            } catch {
                guard !Task.isCancelled else { return }
                self.error = HomeViewModel.message(for: error)
            }
        }
    }

    private func finishWebLogin() {
        guard let session = qrSession else { return }
        actionTask?.cancel()
        actionTask = Task {
            do {
                switch source.id {
                case "appleMusic":
                    guard let s = session as? AppleMusicCompanionLoginSession else { return }
                    try await s.complete()
                case "ytm":
                    guard let s = session as? YTMWebLoginSession else { return }
                    try await s.complete()
                default: return
                }
                guard !Task.isCancelled else { return }
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = HomeViewModel.message(for: error)
            }
        }
    }

    private func submitCookie() {
        busy = true
        error = nil
        actionTask?.cancel()
        actionTask = Task {
            do {
                _ = try await source.login(cookie: cookie)
                guard !Task.isCancelled else { return }
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = HomeViewModel.message(for: error)
            }
            if !Task.isCancelled { busy = false }
        }
    }

    private func resetFlow() {
        qrTask?.cancel()
        qrTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        actionTask?.cancel()
        actionTask = nil
        qrSession?.cancel()
        qrSession = nil
        qrPayload = nil
        stateText = nil
        error = nil
        username = ""
        password = ""
        cookie = ""
        busy = false
        webProgress = 0
    }
}

// MARK: - 可见 WKWebView 登录页（持久化 data store；回跳/落地由代理按音源处理）

private struct LoginWebView: UIViewRepresentable {
    let session: QRLoginSession?
    let sourceID: String
    @Binding var progress: Double
    @Binding var error: String?
    let onComplete: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        if sourceID == "ytm" {
            webView.customUserAgent = YTMClient.desktopChromeUserAgent
        }
        context.coordinator.attach(webView)
        loadIfNeeded(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        // SwiftUI 全程复用同一个 Coordinator：必须把最新的 session/binding 快照同步进去，
        // 否则 makeCoordinator 时 qrSession 还是 nil（onAppear 里异步才赋值），didFinish 拿不到会话 → 登录后无反应。
        context.coordinator.parent = self
        loadIfNeeded(webView)
    }

    private func loadIfNeeded(_ webView: WKWebView) {
        guard webView.url == nil,
              let session,
              let url = URL(string: session.qrPayload),
              !session.qrPayload.isEmpty else { return }
        // 退登后重新打开登录页必须绕过本地/远程缓存，避免 WebKit 直接回放登录态旧页面。
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
        webView.load(request)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LoginWebView?
        private var progressObs: NSKeyValueObservation?
        private var appleMusicProbeTimer: Timer?
        private var appleMusicCompleting = false
        private weak var observedWebView: WKWebView?

        init(parent: LoginWebView) {
            self.parent = parent
        }

        deinit { appleMusicProbeTimer?.invalidate() }

        func attach(_ webView: WKWebView) {
            observedWebView = webView
            progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in
                    self?.parent?.progress = webView.estimatedProgress
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, let parent else {
                decisionHandler(.allow)
                return
            }
            if parent.sourceID == "spotify",
               let host = url.host, host == "127.0.0.1" || host == "localhost" {
                handleSpotifyRedirect(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let parent else { return }
            switch parent.sourceID {
            case "appleMusic":
                // 不再用 URL 路径猜登录态：music.apple.com 登录前后都会跳转到非 /login 路径。
                // 改为探测页内 MusicKit 实例的 isAuthorized，未授权则定时重试（登录可能在页内完成，不一定有新 didFinish）。
                startAppleMusicProbe(webView)
            case "ytm":
                if webView.url?.host?.hasSuffix("youtube.com") == true { completeYTM() }
            default: break
            }
        }

        // MARK: Apple Music 登录态探测

        private func startAppleMusicProbe(_ webView: WKWebView) {
            observedWebView = webView
            guard appleMusicProbeTimer == nil else { return }
            appleMusicProbeTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.probeAppleMusicAuthorized(webView)
            }
            probeAppleMusicAuthorized(webView)
        }

        private func probeAppleMusicAuthorized(_ webView: WKWebView) {
            let js = """
            try {
              const mk = window.MusicKit && window.MusicKit.getInstance && window.MusicKit.getInstance();
              return !!(mk && mk.isAuthorized === true);
            } catch (e) {
              return false;
            }
            """
            Task { @MainActor [weak self] in
                let result = try? await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
                guard (result as? Bool) == true, let self else { return }
                self.completeCompanion()
            }
        }

        private func stopAppleMusicProbe() {
            appleMusicProbeTimer?.invalidate()
            appleMusicProbeTimer = nil
        }

        // MARK: Spotify 回跳拦截

        private func handleSpotifyRedirect(_ url: URL) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let code = items?.first(where: { $0.name == "code" })?.value
            let state = items?.first(where: { $0.name == "state" })?.value
            let errorReason = items?.first(where: { $0.name == "error" })?.value
            Task {
                do {
                    if let errorReason, !errorReason.isEmpty {
                        throw SourceError(.authRequired, "Spotify 授权被拒绝：\(errorReason)")
                    }
                    guard let code, let state,
                          let session = parent?.session as? SpotifyOAuthSession else {
                        throw SourceError(.invalidResponse, "Spotify 回跳缺少 code/state")
                    }
                    try await session.complete(code: code, state: state)
                    parent?.onComplete()
                } catch {
                    parent?.error = HomeViewModel.message(for: error)
                }
            }
        }

        // MARK: Apple Music companion 落地

        private func completeCompanion() {
            guard !appleMusicCompleting else { return }
            appleMusicCompleting = true
            Task { @MainActor in
                do {
                    guard let session = parent?.session as? AppleMusicCompanionLoginSession else {
                        appleMusicCompleting = false
                        return
                    }
                    try await session.complete()
                    stopAppleMusicProbe()
                    parent?.onComplete()
                } catch {
                    // 失败后保持探测存活（允许下次 didFinish / 定时探测重试），页面显示错误并给出下一步机会。
                    appleMusicCompleting = false
                    parent?.error = HomeViewModel.message(for: error)
                    if let webView = observedWebView, appleMusicProbeTimer == nil {
                        startAppleMusicProbe(webView)
                    }
                }
            }
        }

        // MARK: YouTube Music Cookie 落地

        private func completeYTM() {
            Task {
                do {
                    guard let session = parent?.session as? YTMWebLoginSession else { return }
                    try await session.complete()
                    parent?.onComplete()
                } catch {
                    parent?.error = HomeViewModel.message(for: error)
                }
            }
        }
    }
}
