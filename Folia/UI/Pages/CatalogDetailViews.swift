import SwiftUI
import Combine

// MARK: - 专辑 / 歌手详情
// 说明：Core 的 AlbumRef / ArtistRef 未携带音源 id；这里按启用音源顺序尝试，首个返回曲目即采用。
// 后续 Core 模型补齐 source 字段后可改为定向查询。

@MainActor
final class AlbumDetailViewModel: ObservableObject {
    let album: AlbumRef
    @Published var songs: [Song] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let env = AppEnvironment.shared

    init(album: AlbumRef) {
        self.album = album
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var lastError: Error?
        for source in env.sources.enabledSources {
            do {
                let detail = try await source.album(id: album.id)
                songs = detail.songs
                return
            } catch {
                lastError = error
            }
        }
        errorMessage = lastError.map { HomeViewModel.message(for: $0) } ?? FoliaStrings.exploreFailed
    }
}

public struct AlbumDetailView: View {
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: AlbumDetailViewModel

    public init(album: AlbumRef) {
        _viewModel = StateObject(wrappedValue: AlbumDetailViewModel(album: album))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 20) {
                    CoverArtView(url: viewModel.album.coverUrl.flatMap(URL.init(string:)), size: 132)
                    Text(viewModel.album.name).font(.title2.bold())
                    Spacer()
                }

                if viewModel.isLoading && viewModel.songs.isEmpty {
                    StateView(.loading).frame(maxHeight: 200)
                } else if let error = viewModel.errorMessage, viewModel.songs.isEmpty {
                    StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                        Task { await viewModel.load() }
                    })
                } else if viewModel.songs.isEmpty {
                    StateView(.empty(title: FoliaStrings.albums, subtitle: FoliaStrings.exploreEmpty,
                                     systemImage: "square.stack"))
                } else {
                    ForEach(Array(viewModel.songs.enumerated()), id: \.element.uid) { index, song in
                        SongRow(song: song,
                                onTap: { playback.play(songs: viewModel.songs, startAt: index) },
                                onAddToQueue: { playback.appendToQueue([song]) },
                                onPlayNext: { playback.insertNext([song]) })
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(viewModel.album.name)
        .onAppear { Task { await viewModel.load() } }
    }
}

@MainActor
final class ArtistDetailViewModel: ObservableObject {
    let artist: ArtistRef
    @Published var songs: [Song] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let env = AppEnvironment.shared

    init(artist: ArtistRef) {
        self.artist = artist
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var lastError: Error?
        for source in env.sources.enabledSources {
            do {
                let top = try await source.artistTopSongs(id: artist.id)
                songs = top
                return
            } catch {
                lastError = error
            }
        }
        errorMessage = lastError.map { HomeViewModel.message(for: $0) } ?? FoliaStrings.exploreFailed
    }
}

public struct ArtistDetailView: View {
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: ArtistDetailViewModel

    public init(artist: ArtistRef) {
        _viewModel = StateObject(wrappedValue: ArtistDetailViewModel(artist: artist))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 20) {
                    Circle()
                        .fill(Color(css: "#3A3A4A"))
                        .frame(width: 96, height: 96)
                        .overlay(Text(viewModel.artist.name.prefix(1)).font(.largeTitle).foregroundStyle(.white))
                    Text(viewModel.artist.name).font(.title2.bold())
                    Spacer()
                }

                if viewModel.isLoading && viewModel.songs.isEmpty {
                    StateView(.loading).frame(maxHeight: 200)
                } else if let error = viewModel.errorMessage, viewModel.songs.isEmpty {
                    StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                        Task { await viewModel.load() }
                    })
                } else if viewModel.songs.isEmpty {
                    StateView(.empty(title: FoliaStrings.artists, subtitle: FoliaStrings.exploreEmpty,
                                     systemImage: "person"))
                } else {
                    ForEach(Array(viewModel.songs.enumerated()), id: \.element.uid) { index, song in
                        SongRow(song: song,
                                onTap: { playback.play(songs: viewModel.songs, startAt: index) },
                                onAddToQueue: { playback.appendToQueue([song]) },
                                onPlayNext: { playback.insertNext([song]) })
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(viewModel.artist.name)
        .onAppear { Task { await viewModel.load() } }
    }
}
