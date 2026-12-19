import SwiftUI
import Combine

// MARK: - 收藏：各音源红心歌曲聚合

@MainActor
final class FavoritesViewModel: ObservableObject {
    @Published var songs: [Song] = []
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

        var collected: [Song] = []
        var errors: [Error] = []
        let sources = library.accountReadySources.filter { $0.id != "local" && $0.capabilities.contains(.library) }
        var succeeded = 0
        let outcomes = await SourceAggregation.collect(sources: sources) { try await $0.favoriteSongs() }
        for outcome in outcomes {
            switch outcome {
            case .success(let liked):
                collected.append(contentsOf: liked)
                succeeded += 1
            case .failure(let error):
                errors.append(error)
            }
        }

        var seen = Set<String>()
        songs = collected.filter { seen.insert($0.uid).inserted }

        if songs.isEmpty {
            if sources.isEmpty {
                errorMessage = FoliaStrings.loginRequired
            } else if succeeded == 0, let err = HomeViewModel.aggregateMessage(for: errors) {
                errorMessage = err
            }
        }
    }

    func toggleLike(_ song: Song) async {
        guard let source = library.enabledSources.first(where: { $0.id == song.source }) else { return }
        do {
            let currentlyLiked = (try? await source.isLiked(song: song)) ?? false
            try await source.setLiked(song: song, liked: !currentlyLiked)
            if currentlyLiked {
                songs.removeAll { $0.uid == song.uid }
            }
        } catch {
            errorMessage = HomeViewModel.message(for: error)
        }
    }
}

public struct FavoritesView: View {
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: FavoritesViewModel

    public init(library: LibraryBridge) {
        _viewModel = StateObject(wrappedValue: FavoritesViewModel(library: library))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if viewModel.isLoading && viewModel.songs.isEmpty {
                    StateView(.loading).frame(maxHeight: 240)
                } else if let error = viewModel.errorMessage, viewModel.songs.isEmpty {
                    StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                        Task { await viewModel.load() }
                    })
                } else if viewModel.songs.isEmpty {
                    StateView(.empty(title: FoliaStrings.favorites,
                                     subtitle: "在歌曲上点爱心，收藏会出现在这里。",
                                     systemImage: "heart"))
                } else {
                    ForEach(Array(viewModel.songs.enumerated()), id: \.element.uid) { index, song in
                        SongRow(song: song,
                                isLiked: true,
                                onTap: { playback.play(songs: viewModel.songs, startAt: index) },
                                onLike: { Task { await viewModel.toggleLike(song) } },
                                onAddToQueue: { playback.appendToQueue([song]) },
                                onPlayNext: { playback.insertNext([song]) })
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(FoliaStrings.favorites)
        .onAppear { Task { await viewModel.load() } }
    }
}
