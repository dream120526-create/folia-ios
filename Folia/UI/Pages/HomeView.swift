import SwiftUI
import Combine

// MARK: - 主页：推荐 / 日推 / 最近播放 / 收藏与歌单入口（对齐上游首页栏目）

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var daily: [Song] = []
    @Published var recommended: [Song] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let library: LibraryBridge

    init(library: LibraryBridge) {
        self.library = library
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let sources = library.enabledSources
        guard !sources.isEmpty else { return }

        var daily: [Song] = []
        for source in sources {
            let songs = (try? await source.dailyRecommendations()) ?? []
            if !songs.isEmpty { daily = songs; break }
        }
        self.daily = daily

        var rec: [Song] = []
        for source in sources {
            let songs = (try? await source.dailyRecommendations()) ?? []
            rec.append(contentsOf: songs)
            if rec.count >= 20 { break }
        }
        self.recommended = Array(rec.prefix(20))

        if daily.isEmpty && rec.isEmpty {
            errorMessage = FoliaStrings.exploreEmpty
        }
    }

    static func message(for error: Error) -> String {
        guard let sourceError = error as? SourceError else { return FoliaStrings.exploreFailed }
        let detail = sourceError.message.trimmingCharacters(in: .whitespacesAndNewlines)
        switch sourceError.code {
        case .network, .rateLimited:
            return FoliaStrings.weakNetwork
        case .authRequired:
            // 区分「未登录」「需要验证/会话无效」与真正的登录过期，避免所有鉴权失败都笼统显示「登录已过期」。
            if detail.contains("未登录") || detail.contains("尚未登录") { return FoliaStrings.loginRequired }
            if !detail.isEmpty { return detail }
            return FoliaStrings.loginExpired
        case .notAvailable, .regionBlocked, .copyrightBlocked, .vipRequired:
            return detail.isEmpty ? FoliaStrings.exploreFailed : detail
        case .notConfigured:
            return detail.isEmpty ? FoliaStrings.loginRequired : detail
        default:
            return FoliaStrings.exploreFailed
        }
    }
}

public struct HomeView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: HomeViewModel

    public init(library: LibraryBridge) {
        _viewModel = StateObject(wrappedValue: HomeViewModel(library: library))
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                entryCards

                if viewModel.isLoading {
                    StateView(.loading)
                        .frame(maxHeight: 240)
                } else if let error = viewModel.errorMessage, viewModel.daily.isEmpty && viewModel.recommended.isEmpty {
                    StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                        Task { await viewModel.load() }
                    })
                    .frame(maxHeight: 240)
                }

                if !viewModel.daily.isEmpty {
                    SongSection(title: FoliaStrings.dailyRecommend, songs: viewModel.daily,
                                onTap: { playback.play(songs: viewModel.daily, startAt: $0) })
                }

                if !viewModel.recommended.isEmpty {
                    SongSection(title: FoliaStrings.recommendations, songs: viewModel.recommended,
                                onTap: { playback.play(songs: viewModel.recommended, startAt: $0) })
                }

                if !playback.queue.isEmpty {
                    SongSection(title: FoliaStrings.recentlyPlayed, songs: playback.queue,
                                onTap: { playback.jump(to: $0) })
                }
            }
            .padding(24)
        }
        .onAppear {
            Task { await viewModel.load() }
        }
        .refreshable {
            await viewModel.load()
        }
    }

    // MARK: 入口卡片：收藏 / 歌单 / 本地曲库

    private var entryCards: some View {
        HStack(spacing: 16) {
            EntryCard(systemImage: "heart.fill", title: FoliaStrings.favorites, tint: Color(css: "#F26D8D")) {
                nav.push(.favorites)
            }
            EntryCard(systemImage: "music.note.list", title: FoliaStrings.playlists, tint: Color(css: "#8B7CF6")) {
                nav.select(.playlists)
            }
            EntryCard(systemImage: "folder", title: FoliaStrings.library, tint: Color(css: "#5FB8A6")) {
                nav.select(.library)
            }
        }
    }
}

/// 横向滚动歌曲卡片组。
private struct SongSection: View {
    let title: String
    let songs: [Song]
    let onTap: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(Array(songs.enumerated()), id: \.element.uid) { index, song in
                        SongCard(song: song) { onTap(index) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct SongCard: View {
    let song: Song
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                CoverArtView(url: song.coverUrl.flatMap(URL.init(string:)), size: 132)
                Text(song.title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(FoliaFormatters.songSubtitle(song))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 132)
        }
        .buttonStyle(.plain)
    }
}

private struct EntryCard: View {
    let systemImage: String
    let title: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(16)
            .foliaGlass(tier: .thin, cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }
}
