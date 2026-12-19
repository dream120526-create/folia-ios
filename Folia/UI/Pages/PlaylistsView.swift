import SwiftUI
import Combine

// MARK: - 歌单页：各音源用户歌单聚合

@MainActor
final class PlaylistsModel: ObservableObject {
    @Published var playlists: [PlaylistSummary] = []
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
        var seen = Set<String>()
        playlists = list.filter { seen.insert($0.uid).inserted }

        if playlists.isEmpty {
            if sources.isEmpty {
                errorMessage = FoliaStrings.loginRequired
            } else if succeeded == 0, let err = HomeViewModel.aggregateMessage(for: errors) {
                errorMessage = err
            }
        }
    }
}

public struct PlaylistsView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @StateObject private var model: PlaylistsModel

    public init(library: LibraryBridge) {
        _model = StateObject(wrappedValue: PlaylistsModel(library: library))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.isLoading && model.playlists.isEmpty {
                    StateView(.loading).frame(maxHeight: 240)
                } else if let error = model.errorMessage, model.playlists.isEmpty {
                    StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                        Task { await model.load() }
                    })
                } else if model.playlists.isEmpty {
                    StateView(.empty(title: FoliaStrings.playlists,
                                     subtitle: FoliaStrings.exploreEmpty,
                                     systemImage: "music.note.list"))
                } else {
                    ForEach(model.playlists) { playlist in
                        Button {
                            nav.push(.playlist(playlist))
                        } label: {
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
            }
            .padding(24)
        }
        .navigationTitle(FoliaStrings.playlists)
        .onAppear { Task { await model.load() } }
    }
}
