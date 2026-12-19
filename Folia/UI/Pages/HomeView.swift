import SwiftUI
import Combine

// MARK: - 主页数据模型：账号就绪音源并发聚合（日推 + 歌单）

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var daily: [Song] = []
    @Published var recommended: [Song] = []
    @Published var favoriteSongs: [Song] = []
    @Published var playlists: [PlaylistSummary] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let library: LibraryBridge
    private var pendingReload = false

    init(library: LibraryBridge) {
        self.library = library
    }

    func load() async {
        if isLoading {
            pendingReload = true
            return
        }
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            if pendingReload {
                pendingReload = false
                Task { await self.load() }
            }
        }

        let recSources = library.enabledSources.filter {
            $0.availability == .ready && $0.capabilities.contains(.recommendations)
        }
        let libSources = library.enabledSources.filter {
            $0.id != "local" && $0.availability == .ready && $0.capabilities.contains(.library)
        }

        // 日推与歌单两个请求组并发；每个组内各音源也并发（过去逐源串行 + 日推重复请求两次，
        // 一个超时音源会把首屏拖到 15–30 秒）。
        async let recommendationResults = SourceAggregation.collect(sources: recSources) {
            try await $0.dailyRecommendations()
        }
        async let playlistResults = SourceAggregation.collect(sources: libSources) {
            try await $0.userPlaylists()
        }
        async let favoriteResults = SourceAggregation.collect(sources: libSources) {
            try await $0.favoriteSongs()
        }
        let recOutcomes = await recommendationResults
        let playlistOutcomes = await playlistResults
        let favoriteOutcomes = await favoriteResults

        var errors: [Error] = []
        var dailyCandidate: [Song] = []
        var recommendedAll: [Song] = []
        for outcome in recOutcomes {
            switch outcome {
            case .success(let songs):
                if dailyCandidate.isEmpty && !songs.isEmpty { dailyCandidate = songs }
                recommendedAll.append(contentsOf: songs)
            case .failure(let error):
                errors.append(error)
            }
        }
        var seenSongs = Set<String>()
        let recommendedUnique = recommendedAll.filter { seenSongs.insert($0.uid).inserted }

        var mergedPlaylists: [PlaylistSummary] = []
        var seenPlaylists = Set<String>()
        for outcome in playlistOutcomes {
            switch outcome {
            case .success(let lists):
                for playlist in lists where seenPlaylists.insert(playlist.uid).inserted {
                    mergedPlaylists.append(playlist)
                }
            case .failure(let error):
                errors.append(error)
            }
        }

        var mergedFavorites: [Song] = []
        var seenFavoriteIDs = Set<String>()
        for outcome in favoriteOutcomes {
            switch outcome {
            case .success(let songs):
                for song in songs where seenFavoriteIDs.insert(song.uid).inserted {
                    mergedFavorites.append(song)
                }
            case .failure(let error):
                errors.append(error)
            }
        }

        daily = dailyCandidate
        recommended = Array(recommendedUnique.prefix(20))
        favoriteSongs = Array(mergedFavorites.prefix(80))
        playlists = mergedPlaylists

        if daily.isEmpty && recommended.isEmpty && favoriteSongs.isEmpty && playlists.isEmpty {
            let hasReadySource = library.enabledSources.contains { $0.availability == .ready }
            if !hasReadySource {
                // 没登录任何账号不是网络错误；过去这里静默或显示「网络弱」。
                errorMessage = FoliaStrings.loginRequired
            } else if let aggregated = Self.aggregateMessage(for: errors) {
                errorMessage = aggregated
            }
        }
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let sourceError = error as? SourceError {
            let detail = sourceError.message.lowercased()
            if sourceError.code == .unknown && (detail.contains("取消") || detail.contains("cancel")) {
                return true
            }
        }
        return false
    }

    /// 多源错误聚合：优先暴露可操作的问题（登录失效 → 真断网 → 服务不可用 → 限流 → 其它）。
    static func aggregateMessage(for errors: [Error]) -> String? {
        let meaningful = errors.filter { !isCancellation($0) }
        guard !meaningful.isEmpty else { return nil }
        if let auth = meaningful.first(where: {
            guard let se = $0 as? SourceError else { return false }
            return se.code == .authRequired || se.code == .notConfigured
        }) {
            return message(for: auth)
        }
        if let connectivity = meaningful.first(where: {
            guard let se = $0 as? SourceError else { return false }
            return se.code == .network && se.isConnectivityFailure
        }) {
            return message(for: connectivity)
        }
        if let server = meaningful.first(where: {
            guard let se = $0 as? SourceError else { return false }
            switch se.code {
            case .network, .unknown:
                return true
            case .invalidResponse:
                return se.httpStatus.map { $0 >= 500 } ?? true
            default:
                return false
            }
        }) {
            return message(for: server)
        }
        if let rate = meaningful.first(where: { ($0 as? SourceError)?.code == .rateLimited }) {
            return message(for: rate)
        }
        return message(for: meaningful[0])
    }

    /// 把错误映射成用户可读文案。
    /// 关键：只有 isConnectivityFailure 的 .network 才允许出现「网络较弱」，
    /// 5xx / 429 / 解析失败 / 网页通道 JS 异常都有各自的真实文案。
    static func message(for error: Error) -> String {
        if isCancellation(error) { return FoliaStrings.requestCancelled }
        if let urlError = error as? URLError {
            let mapped = SourceError.transport(urlError, message: urlError.localizedDescription)
            return message(for: mapped)
        }
        guard let sourceError = error as? SourceError else { return FoliaStrings.exploreFailed }
        let detail = sourceError.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = detail.lowercased()

        switch sourceError.code {
        case .network:
            if sourceError.isConnectivityFailure {
                return FoliaStrings.weakNetwork
            }
            if let status = sourceError.httpStatus, status >= 500 || status == 408 {
                return FoliaStrings.serverUnavailable
            }
            if detail.contains("暂不可用") || detail.contains("服务不可用") || detail.contains("服务端错误") {
                return FoliaStrings.serverUnavailable
            }
            // 超时（服务端卡住或本机网络慢都可能发生）单独提示，不武断归为「网络较弱」。
            if detail.contains("超时") || lower.contains("timed out") || lower.contains("timeout") {
                return FoliaStrings.requestTimeout
            }
            // 兼容尚未迁移的旧调用点：detail 明确是离线才归为弱网。
            if detail.contains("离线") || lower.contains("offline") {
                return FoliaStrings.weakNetwork
            }
            return detail.isEmpty ? FoliaStrings.serverUnavailable : detail
        case .rateLimited:
            if detail.contains("风控") || detail.contains("验证码") || lower.contains("captcha") {
                return detail
            }
            return FoliaStrings.tooManyRequests
        case .authRequired:
            // 区分「未登录」「需要验证/会话无效」与真正的登录过期，避免所有鉴权失败都笼统显示「登录已过期」。
            if detail.contains("未登录") || detail.contains("尚未登录") { return FoliaStrings.loginRequired }
            if !detail.isEmpty { return detail }
            return FoliaStrings.loginExpired
        case .invalidResponse:
            return detail.isEmpty ? FoliaStrings.exploreFailed : detail
        case .unknown:
            // 已带明确中文上下文/来源的脚本链路错误（如「Apple Music 网页通道...」）直接展示，
            // 不再吞成含糊的「服务暂时不可用」；纯英文系统错误仍回落通用文案。
            if detail.isEmpty { return FoliaStrings.serverUnavailable }
            if detail.contains("未配置") { return detail }
            let hasCJK = detail.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
            if hasCJK || detail.hasPrefix("Apple Music") { return detail }
            return FoliaStrings.serverUnavailable
        case .notConfigured:
            return detail.isEmpty ? FoliaStrings.loginRequired : detail
        case .notAvailable, .regionBlocked, .copyrightBlocked, .vipRequired:
            return detail.isEmpty ? FoliaStrings.exploreFailed : detail
        }
    }
}

// MARK: - 主页：原版 Folia / Bravais 海报墙

public struct HomeView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @ObservedObject private var library: LibraryBridge
    @StateObject private var viewModel: HomeViewModel

    public init(library: LibraryBridge) {
        _library = ObservedObject(wrappedValue: library)
        _viewModel = StateObject(wrappedValue: HomeViewModel(library: library))
    }

    private var feed: WallHomeFeed {
        WallHomeBuilder.build(
            daily: viewModel.daily,
            recommended: viewModel.recommended,
            favoriteSongs: viewModel.favoriteSongs,
            playlists: viewModel.playlists,
            localSongs: Array(library.localSongs.prefix(12)),
            queue: Array(playback.queue.suffix(8))
        )
    }

    public var body: some View {
        HomeWallCanvas(
            feed: feed,
            isLoading: viewModel.isLoading,
            errorMessage: viewModel.errorMessage,
            onRetry: { Task { await viewModel.load() } },
            onOpenSettings: { nav.presentSettings() },
            onOpenSearch: { nav.select(.search) },
            onActivate: { handleTap($0, feed: feed) }
        )
        .onAppear {
            Task { await viewModel.load() }
        }
        .onChange(of: nav.settingsPresented) { presented in
            // 在设置里登录/退登/切换音源后关掉设置面板，首页墙立即按最新账号状态重载。
            guard !presented else { return }
            Task { await viewModel.load() }
        }
        .refreshable {
            await viewModel.load()
        }
    }

    private func handleTap(_ tile: WallTile, feed: WallHomeFeed) {
        switch tile.kind {
        case .song(let song):
            if let index = feed.playableSongs.firstIndex(where: { $0.uid == song.uid }) {
                playback.play(songs: feed.playableSongs, startAt: index)
            } else {
                playback.play(song: song)
            }
            nav.openPlayer()
        case .playlist(let playlist):
            nav.push(.playlist(playlist))
        case .action(let action):
            switch action {
            case .favorites:
                nav.push(.favorites)
            case .daily:
                if feed.playableSongs.isEmpty {
                    Task { await viewModel.load() }
                } else {
                    playback.play(songs: feed.playableSongs, startAt: 0)
                    nav.openPlayer()
                }
            case .local:
                nav.select(.library)
            case .playlists:
                nav.select(.playlists)
            case .search:
                nav.select(.search)
            }
        }
    }
}