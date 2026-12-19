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
        if ProcessInfo.processInfo.arguments.contains("-uiTestSeedWall") {
            let seed = Self.uiTestSeed()
            daily = seed.daily
            recommended = seed.recommended
            favoriteSongs = seed.favorites
            playlists = seed.playlists
            errorMessage = nil
            isLoading = false
            return
        }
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
        let hasReadySource = library.enabledSources.contains { $0.availability == .ready }
        let hadContent = !daily.isEmpty || !recommended.isEmpty || !favoriteSongs.isEmpty || !playlists.isEmpty

        // 首页全空且错误均为临时性（5xx/网络/解析不到）时自动重试两次（1.2s、2.4s），
        // 避免上游偶发 502 一闪就把「服务暂时不可用」直接甩给用户；
        // 非临时性错误（未登录/地区限制等）不空等，立即展示可操作文案。
        var result = HomeFetchResult()
        var attempt = 0
        while true {
            result = await fetchAggregated(recSources: recSources, libSources: libSources)
            if result.hasContent || !hasReadySource || attempt >= 2 { break }
            if !Self.isTransientAggregate(result.errors) { break }
            attempt += 1
            let delay: UInt64 = attempt == 1 ? 1_200_000_000 : 2_400_000_000
            try? await Task.sleep(nanoseconds: delay)
            if Task.isCancelled { break }
        }

        if result.hasContent {
            daily = result.daily
            recommended = result.recommended
            favoriteSongs = result.favorites
            playlists = result.playlists
            errorMessage = nil
        } else if !hasReadySource {
            // 没登录任何账号不是网络错误；过去这里静默或显示「网络弱」。
            daily = []
            recommended = []
            favoriteSongs = []
            playlists = []
            errorMessage = FoliaStrings.loginRequired
        } else if hadContent {
            // 刷新遇到临时故障时保留上一次成功渲染的整面墙，不清空、不弹服务不可用。
            FoliaLog.info("Home", "refresh failed, keeping previous feed (errors=\(result.errors.count))")
            errorMessage = nil
        } else if let aggregated = Self.aggregateMessage(for: result.errors) {
            errorMessage = aggregated
        }
    }

    private struct HomeFetchResult {
        var daily: [Song] = []
        var recommended: [Song] = []
        var favorites: [Song] = []
        var playlists: [PlaylistSummary] = []
        var errors: [Error] = []
        var hasContent: Bool {
            !daily.isEmpty || !recommended.isEmpty || !favorites.isEmpty || !playlists.isEmpty
        }
    }

    /// 日推与歌单两个请求组并发；每个组内各音源也并发（过去逐源串行 + 日推重复请求两次，
    /// 一个超时音源会把首屏拖到 15–30 秒）。
    private func fetchAggregated(recSources: [AudioSource], libSources: [AudioSource]) async -> HomeFetchResult {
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

        var result = HomeFetchResult()
        var dailyCandidate: [Song] = []
        var recommendedAll: [Song] = []
        for outcome in recOutcomes {
            switch outcome {
            case .success(let songs):
                if dailyCandidate.isEmpty && !songs.isEmpty { dailyCandidate = songs }
                recommendedAll.append(contentsOf: songs)
            case .failure(let error):
                result.errors.append(error)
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
                result.errors.append(error)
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
                result.errors.append(error)
            }
        }

        result.daily = dailyCandidate
        result.recommended = Array(recommendedUnique.prefix(20))
        result.favorites = Array(mergedFavorites.prefix(80))
        result.playlists = mergedPlaylists
        return result
    }

    /// 是否全部为值得自动重试的临时性错误：5xx / 408 / 连接中断 / 未知系统错误 / 解析失败。
    static func isTransientAggregate(_ errors: [Error]) -> Bool {
        let meaningful = errors.filter { !isCancellation($0) }
        guard !meaningful.isEmpty else { return false }
        return meaningful.allSatisfy { error in
            if let urlError = error as? URLError { return urlError.code != .badURL }
            guard let sourceError = error as? SourceError else { return false }
            switch sourceError.code {
            case .network, .unknown:
                return true
            case .invalidResponse:
                let status = sourceError.httpStatus ?? 0
                return status == 0 || status == 408 || status >= 500
            default:
                return false
            }
        }
    }

    /// UI 测试专用种子：不触网、不依赖登录，让 48 槽墙完整铺满歌曲/歌单/功能卡。
    /// 歌曲指向临时生成的 30 秒静音 WAV（source=local），这样点播放键能真实走通本地播放链路，
    /// 当前曲保持「雨爱」且 isPlaying 变 true，不会因网络失败触发自动跳歌。
    static func uiTestSeed() -> (daily: [Song], recommended: [Song], favorites: [Song], playlists: [PlaylistSummary]) {
        let baseTitles = ["雨爱", "晴天", "夜曲", "七里香", "稻香", "搁浅", "一路向北", "青花瓷", "兰亭序", "发如雪",
                      "珊瑚海", "枫", "退后", "彩虹", "蒲公英的约定", "简单爱", "屋顶", "星晴", "可爱女人", "龙卷风",
                      "半岛铁盒", "暗号", "回到过去", "轨迹", "断了的弦", "东风破", "以父之名", "三年二班", "她的睫毛", "你听得到"]
        // 至少 60 首 → 5 功能卡 + 2 歌单 + 首屏 48 槽全部是不同的磁贴，不出现周期性重复卡。
        let titles = baseTitles + (31...60).map { "测试歌曲 \($0)" }
        let seedAudioPath = writeSilentSeedWAV()
        let songs: [Song] = titles.enumerated().map { index, title in
            Song(source: "local", id: "seed-\(index)", title: title,
                 artists: [ArtistRef(id: "artist-\(index % 5)", name: ["周杰伦", "杨丞琳", "林俊杰", "孙燕姿", "陈奕迅"][index % 5])],
                 album: AlbumRef(id: "album-\(index % 8)", name: "专辑 \(index % 8 + 1)"),
                 durationMs: 300_000,
                 coverUrl: nil,
                 localPath: seedAudioPath)
        }
        let playlists = [
            PlaylistSummary(source: "local", id: "pl-1", name: "华语流行精选", coverUrl: nil, trackCount: 48, creator: "Folia"),
            PlaylistSummary(source: "local", id: "pl-2", name: "深夜循环", coverUrl: nil, trackCount: 24, creator: "Folia"),
        ]
        return (songs, Array(songs.prefix(20)), Array(songs.prefix(12)), playlists)
    }

    /// 生成 300s / 44.1kHz / 16-bit 单声道静音 WAV（约 26MB），仅 -uiTestSeedWall 启动参数下使用。
    /// 时长要够整个 UI 测试跑完：XCTest 在常驻动画下每步 idle 等很久，30s 会在进播放页前播完→自动切歌→
    /// 「播放页应显示《雨爱》实际：晴天」这类超时误报（CI 50508636464 实测）。
    static func writeSilentSeedWAV() -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("folia-ui-seed-silence.wav")
        let sampleRate: UInt32 = 44_100
        let seconds: UInt32 = 300
        let dataSize = sampleRate * seconds * 2
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? NSNumber, fileSize.intValue == Int(dataSize) + 44 {
            return url.path
        }
        var data = Data(capacity: Int(dataSize) + 44)
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16))
        appendLE(UInt16(1))              // PCM
        appendLE(UInt16(1))              // mono
        appendLE(sampleRate)
        appendLE(sampleRate * 2)         // byte rate
        appendLE(UInt16(2))              // block align
        appendLE(UInt16(16))             // bits per sample
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize)
        data.append(Data(count: Int(dataSize)))
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            FoliaLog.info("UITest", "seed wav write failed: \(error.localizedDescription)")
        }
        return url.path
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
            // 网页通道/WKWebView 注入脚本异常已带上明确来源，直接展示便于定位；
            // 底层系统错误（WKErrorDomain、NSError 等原文）仍回落通用文案。
            if detail.contains("未配置") { return detail }
            if detail.contains("网页通道") { return detail }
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
            onActivate: { handleTap($0, feed: feed) },
            onOpenPlayer: { nav.openPlayer() }
        )
        .onAppear {
            Task { await viewModel.load() }
        }
        .onChange(of: nav.settingsPresented) { presented in
            // 在设置里登录/退登/切换音源后关掉设置面板，首页墙立即按最新账号状态重载。
            guard !presented else { return }
            Task { await viewModel.load() }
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