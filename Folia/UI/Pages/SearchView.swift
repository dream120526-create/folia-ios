import SwiftUI
import Combine

// MARK: - 搜索：多音源联邦搜索，单曲 / 专辑 / 歌单分页结果

@MainActor
final class SearchViewModel: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable {
        case song, album, playlist
        var id: String { rawValue }
        var title: String {
            switch self {
            case .song: return FoliaStrings.kindSong
            case .album: return FoliaStrings.kindAlbum
            case .playlist: return FoliaStrings.kindPlaylist
            }
        }
    }

    @Published var query = ""
    @Published var kind: Kind = .song
    @Published var songs: [Song] = []
    @Published var albums: [AlbumRef] = []
    @Published var artists: [ArtistRef] = []
    @Published var playlists: [PlaylistSummary] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var hasMore = false

    private var page = 1
    private let library: LibraryBridge
    /// 搜索代次：新搜索发起即递增，旧请求返回时代次不符直接丢弃，避免旧结果覆盖/混入新结果。
    private var searchGeneration = 0

    init(library: LibraryBridge) {
        self.library = library
    }

    func search() async {
        searchGeneration &+= 1
        let generation = searchGeneration
        page = 1
        songs = []; albums = []; artists = []; playlists = []
        await runSearch(page: 1, generation: generation)
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        let generation = searchGeneration
        page += 1
        await runSearch(page: page, generation: generation)
    }

    private func runSearch(page: Int, generation: Int) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { if generation == searchGeneration { isLoading = false } }

        let sources = library.enabledSources.filter {
            $0.availability == .ready && $0.capabilities.contains(.search)
        }
        guard !sources.isEmpty else {
            guard generation == searchGeneration else { return }
            hasMore = false
            errorMessage = library.enabledSources.isEmpty ? FoliaStrings.loginRequired : FoliaStrings.exploreEmpty
            return
        }

        // 各音源并发搜索、按原音源顺序合并；过去串行等待每个音源 15s 超时，是搜索「加载慢」的主要来源。
        let outcomes = await SourceAggregation.collect(sources: sources) {
            try await $0.search(keyword: q, page: page, pageSize: 20)
        }
        guard generation == searchGeneration, !Task.isCancelled else { return }

        var errors: [Error] = []
        var anyMore = false
        for outcome in outcomes {
            switch outcome {
            case .success(let result):
                songs = Self.dedupSongs(songs + result.songs)
                albums = Self.dedupAlbums(albums + result.albums)
                artists = Self.dedupArtists(artists + result.artists)
                playlists = Self.dedupPlaylists(playlists + result.playlists)
                anyMore = anyMore || result.hasMore
            case .failure(let error):
                errors.append(error)
            }
        }
        hasMore = anyMore

        if songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty {
            if let err = HomeViewModel.aggregateMessage(for: errors) {
                errorMessage = err
            } else {
                errorMessage = FoliaStrings.noResults
            }
        }
    }

    private static func dedupSongs(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.uid).inserted }
    }

    private static func dedupAlbums(_ albums: [AlbumRef]) -> [AlbumRef] {
        var seen = Set<String>()
        return albums.filter { seen.insert($0.id).inserted }
    }

    private static func dedupArtists(_ artists: [ArtistRef]) -> [ArtistRef] {
        var seen = Set<String>()
        return artists.filter { seen.insert($0.id).inserted }
    }

    private static func dedupPlaylists(_ playlists: [PlaylistSummary]) -> [PlaylistSummary] {
        var seen = Set<String>()
        return playlists.filter { seen.insert($0.uid).inserted }
    }
}

public struct SearchView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: SearchViewModel

    public init(library: LibraryBridge) {
        _viewModel = StateObject(wrappedValue: SearchViewModel(library: library))
    }

    public var body: some View {
        VStack(spacing: 16) {
            searchField

            Picker("", selection: $viewModel.kind) {
                ForEach(SearchViewModel.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)

            resultsContent
        }
        .navigationTitle(FoliaStrings.search)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(FoliaStrings.searchPlaceholder, text: $viewModel.query)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .onSubmit { Task { await viewModel.search() } }
            if !viewModel.query.isEmpty {
                Button {
                    viewModel.query = ""
                    Task { await viewModel.search() }
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .foliaGlass(tier: .thin, cornerRadius: 14)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var resultsContent: some View {
        if viewModel.isLoading && viewModel.songs.isEmpty && viewModel.albums.isEmpty && viewModel.playlists.isEmpty {
            StateView(.loading).frame(maxHeight: 240)
        } else if let error = viewModel.errorMessage,
                  viewModel.songs.isEmpty && viewModel.albums.isEmpty && viewModel.playlists.isEmpty {
            StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                Task { await viewModel.search() }
            })
        } else {
            switch viewModel.kind {
            case .song: songResults
            case .album: albumResults
            case .playlist: playlistResults
            }
        }
    }

    private var songResults: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(viewModel.songs.enumerated()), id: \.element.uid) { index, song in
                    SongRow(song: song,
                            onTap: { playback.play(songs: viewModel.songs, startAt: index) },
                            onAddToQueue: { playback.appendToQueue([song]) },
                            onPlayNext: { playback.insertNext([song]) })
                        .listRowBackground(GlassRowBackground { Color.clear })
                }
                if viewModel.hasMore {
                    Button(FoliaStrings.loadMore) { Task { await viewModel.loadMore() } }
                        .padding()
                }
            }
            .padding(24)
        }
    }

    private var albumResults: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                ForEach(viewModel.albums) { album in
                    Button { nav.push(.album(album)) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            CoverArtView(url: album.coverUrl.flatMap(URL.init(string:)), size: 150,
                                         fallbackGlyph: "square.stack")
                            Text(album.name).font(.subheadline).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
    }

    private var playlistResults: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(viewModel.playlists) { playlist in
                    Button { nav.push(.playlist(playlist)) } label: {
                        HStack(spacing: 12) {
                            CoverArtView(url: playlist.coverUrl.flatMap(URL.init(string:)), size: 52,
                                         fallbackGlyph: "music.note.list")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(playlist.name).font(.headline).lineLimit(1)
                                Text(FoliaFormatters.trackCount(playlist.trackCount))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .foliaGlass(tier: .thin, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
    }
}
