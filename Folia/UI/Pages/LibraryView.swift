import SwiftUI
import Combine

// MARK: - 曲库：本地歌曲 + 各音源歌单 / 专辑 / 歌手（十万首列表用 LazyVStack 预取）

@MainActor
final class LibraryViewModel: ObservableObject {
    enum Segment: String, CaseIterable, Identifiable {
        case songs, playlists, albums, artists
        var id: String { rawValue }
        var title: String {
            switch self {
            case .songs: return FoliaStrings.allSongs
            case .playlists: return FoliaStrings.playlists
            case .albums: return FoliaStrings.albums
            case .artists: return FoliaStrings.artists
            }
        }
    }

    @Published var segment: Segment = .songs
    @Published var filter: String = ""
    @Published var songs: [Song] = []
    @Published var playlists: [PlaylistSummary] = []
    @Published var albums: [AlbumRef] = []
    @Published var artists: [ArtistRef] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let library: LibraryBridge

    init(library: LibraryBridge) {
        self.library = library
    }

    func load() async {
        if isLoading { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let local = library.localSongs
        songs = local
        albums = Self.uniqueAlbums(local)
        artists = Self.uniqueArtists(local)

        var list: [PlaylistSummary] = []
        var errors: [Error] = []
        let sources = library.accountReadySources.filter { $0.id != "local" && $0.capabilities.contains(.library) }
        var succeeded = 0
        let outcomes = await SourceAggregation.collect(sources: sources) { try await $0.userPlaylists() }
        for outcome in outcomes {
            switch outcome {
            case .success(let playlists):
                list.append(contentsOf: playlists)
                succeeded += 1
            case .failure(let error):
                errors.append(error)
            }
        }
        playlists = list
        if playlists.isEmpty {
            if sources.isEmpty {
                errorMessage = FoliaStrings.loginRequired
            } else if succeeded == 0, let err = HomeViewModel.aggregateMessage(for: errors) {
                errorMessage = err
            }
        }
    }

    func importFiles(urls: [URL]) async {
        await library.importFiles(urls: urls)
        await load()
    }

    func rescanLocal() {
        library.rescanLocal()
        Task { await load() }
    }

    var filteredSongs: [Song] {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return songs }
        return songs.filter {
            $0.title.lowercased().contains(query)
            || $0.artistNames.lowercased().contains(query)
            || ($0.album?.name.lowercased().contains(query) ?? false)
        }
    }

    private static func uniqueAlbums(_ songs: [Song]) -> [AlbumRef] {
        var seen = Set<String>()
        var result: [AlbumRef] = []
        for song in songs {
            guard let album = song.album, !seen.contains(album.id) else { continue }
            seen.insert(album.id)
            result.append(album)
        }
        return result
    }

    private static func uniqueArtists(_ songs: [Song]) -> [ArtistRef] {
        var seen = Set<String>()
        var result: [ArtistRef] = []
        for song in songs {
            for artist in song.artists where !seen.contains(artist.id) {
                seen.insert(artist.id)
                result.append(artist)
            }
        }
        return result
    }
}

public struct LibraryView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: LibraryViewModel
    @State private var showPicker = false

    public init(library: LibraryBridge) {
        _viewModel = StateObject(wrappedValue: LibraryViewModel(library: library))
    }

    public var body: some View {
        VStack(spacing: 16) {
            Picker("", selection: $viewModel.segment) {
                ForEach(LibraryViewModel.Segment.allCases) { segment in
                    Text(segment.title).tag(segment)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)

            switch viewModel.segment {
            case .songs: songsContent
            case .playlists: playlistsContent
            case .albums: albumsContent
            case .artists: artistsContent
            }
        }
        .navigationTitle(FoliaStrings.library)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    Button {
                        viewModel.rescanLocal()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        showPicker = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(kind: .audio, allowsMultiple: true) { urls in
                guard !urls.isEmpty else { return }
                Task { await viewModel.importFiles(urls: urls) }
            }
        }
        .onAppear { Task { await viewModel.load() } }
    }

    // MARK: 歌曲

    private var songsContent: some View {
        Group {
            if viewModel.isLoading && viewModel.songs.isEmpty {
                StateView(.loading).frame(maxHeight: 240)
            } else if viewModel.filteredSongs.isEmpty {
                StateView(.empty(title: FoliaStrings.noLocalMusic,
                                 subtitle: FoliaStrings.libraryEmpty,
                                 systemImage: "music.note"))
            } else {
                List {
                    ForEach(Array(viewModel.filteredSongs.enumerated()), id: \.element.uid) { index, song in
                        SongRow(song: song,
                                onTap: { playback.play(songs: viewModel.filteredSongs, startAt: index) },
                                onAddToQueue: { playback.appendToQueue([song]) },
                                onPlayNext: { playback.insertNext([song]) })
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                }
                .listStyle(.plain)
                .searchable(text: $viewModel.filter, placement: .navigationBarDrawer(displayMode: .always))
            }
        }
    }

    // MARK: 歌单

    private var playlistsContent: some View {
        Group {
            if let error = viewModel.errorMessage, viewModel.playlists.isEmpty {
                StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                    Task { await viewModel.load() }
                })
            } else if viewModel.playlists.isEmpty {
                StateView(.empty(title: FoliaStrings.playlists, subtitle: FoliaStrings.exploreEmpty,
                                 systemImage: "music.note.list"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.playlists) { playlist in
                            PlaylistRow(playlist: playlist) {
                                nav.push(.playlist(playlist))
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
    }

    // MARK: 专辑

    private var albumsContent: some View {
        Group {
            if viewModel.albums.isEmpty {
                StateView(.empty(title: FoliaStrings.albums, subtitle: FoliaStrings.noLocalMusic,
                                 systemImage: "square.stack"))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                        ForEach(viewModel.albums) { album in
                            AlbumCard(album: album) { nav.push(.album(album)) }
                        }
                    }
                    .padding(24)
                }
            }
        }
    }

    // MARK: 歌手

    private var artistsContent: some View {
        Group {
            if viewModel.artists.isEmpty {
                StateView(.empty(title: FoliaStrings.artists, subtitle: FoliaStrings.noLocalMusic,
                                 systemImage: "person"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.artists) { artist in
                            ArtistRow(artist: artist) { nav.push(.artist(artist)) }
                        }
                    }
                    .padding(24)
                }
            }
        }
    }
}

// MARK: - 行 / 卡片

private struct PlaylistRow: View {
    let playlist: PlaylistSummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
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

private struct AlbumCard: View {
    let album: AlbumRef
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                CoverArtView(url: album.coverUrl.flatMap(URL.init(string:)), size: 150,
                             fallbackGlyph: "square.stack")
                Text(album.name).font(.subheadline).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ArtistRow: View {
    let artist: ArtistRef
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(css: "#3A3A4A"))
                    .frame(width: 48, height: 48)
                    .overlay(Text(artist.name.prefix(1)).font(.title3).foregroundStyle(.white))
                Text(artist.name).font(.headline)
                Spacer()
            }
            .padding(12)
            .foliaGlass(tier: .thin, cornerRadius: 14)
        }
        .buttonStyle(.plain)
    }
}
