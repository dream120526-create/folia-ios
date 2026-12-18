import SwiftUI
import Combine

// MARK: - 歌单详情：封面 / 标题 / 播放全部 / 随机播放 / 曲目列表

@MainActor
final class PlaylistDetailViewModel: ObservableObject {
    let summary: PlaylistSummary
    @Published var songs: [Song] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let env = AppEnvironment.shared

    init(summary: PlaylistSummary) {
        self.summary = summary
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        guard let source = env.sources.source(summary.source) else {
            errorMessage = FoliaStrings.notConfigured
            return
        }
        do {
            let detail = try await source.playlist(id: summary.id)
            songs = detail.songs
        } catch {
            errorMessage = HomeViewModel.message(for: error)
        }
    }
}

public struct PlaylistDetailView: View {
    @EnvironmentObject private var playback: PlaybackBridge
    @StateObject private var viewModel: PlaylistDetailViewModel

    public init(summary: PlaylistSummary) {
        _viewModel = StateObject(wrappedValue: PlaylistDetailViewModel(summary: summary))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                HStack(spacing: 12) {
                    Button {
                        playback.play(songs: viewModel.songs, startAt: 0)
                    } label: {
                        Label(FoliaStrings.playAll, systemImage: "play.fill")
                            .padding(.horizontal, 18).padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.songs.isEmpty)

                    Button {
                        playback.shuffleEnabled = true
                        playback.play(songs: viewModel.songs, startAt: 0)
                    } label: {
                        Label(FoliaStrings.shufflePlay, systemImage: "shuffle")
                            .padding(.horizontal, 18).padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.songs.isEmpty)
                }

                songsContent
            }
            .padding(24)
        }
        .navigationTitle(viewModel.summary.name)
        .onAppear { Task { await viewModel.load() } }
    }

    private var header: some View {
        HStack(spacing: 20) {
            CoverArtView(url: viewModel.summary.coverUrl.flatMap(URL.init(string:)), size: 132,
                         fallbackGlyph: "music.note.list")
            VStack(alignment: .leading, spacing: 8) {
                Text(viewModel.summary.name)
                    .font(.title2.bold())
                    .lineLimit(2)
                if let creator = viewModel.summary.creator, !creator.isEmpty {
                    Text(creator).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(FoliaFormatters.trackCount(viewModel.summary.trackCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var songsContent: some View {
        if viewModel.isLoading && viewModel.songs.isEmpty {
            StateView(.loading).frame(maxHeight: 240)
        } else if let error = viewModel.errorMessage, viewModel.songs.isEmpty {
            StateView(.error(message: error, retryTitle: FoliaStrings.retry) {
                Task { await viewModel.load() }
            })
        } else if viewModel.songs.isEmpty {
            StateView(.empty(title: FoliaStrings.playlists, subtitle: FoliaStrings.exploreEmpty,
                             systemImage: "music.note.list"))
        } else {
            LazyVStack(spacing: 10) {
                ForEach(Array(viewModel.songs.enumerated()), id: \.element.uid) { index, song in
                    SongRow(song: song,
                            onTap: { playback.play(songs: viewModel.songs, startAt: index) },
                            onAddToQueue: { playback.appendToQueue([song]) },
                            onPlayNext: { playback.insertNext([song]) })
                        .listRowBackground(GlassRowBackground { Color.clear })
                }
            }
        }
    }
}
