import SwiftUI

// MARK: - 歌曲行（列表 / 搜索 / 队列 / 收藏共用）

public struct SongRow: View {
    private let song: Song
    private let isLiked: Bool
    private let showSource: Bool
    private let onTap: () -> Void
    private let onLike: (() -> Void)?
    private let onAddToQueue: (() -> Void)?
    private let onPlayNext: (() -> Void)?

    public init(song: Song,
                isLiked: Bool = false,
                showSource: Bool = true,
                onTap: @escaping () -> Void,
                onLike: (() -> Void)? = nil,
                onAddToQueue: (() -> Void)? = nil,
                onPlayNext: (() -> Void)? = nil) {
        self.song = song
        self.isLiked = isLiked
        self.showSource = showSource
        self.onTap = onTap
        self.onLike = onLike
        self.onAddToQueue = onAddToQueue
        self.onPlayNext = onPlayNext
    }

    private var coverURL: URL? { song.coverUrl.flatMap(URL.init(string:)) }
    private var subtitle: String { FoliaFormatters.songSubtitle(song) }

    public var body: some View {
        HStack(spacing: 12) {
            CoverArtView(url: coverURL, size: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if showSource {
                        SourceMarkBadge(glyph: SourceRegistry.shared.source(song.source)?.markGlyph ?? "♪",
                                        colorHex: SourceRegistry.shared.source(song.source)?.markColorHex ?? "#3A3A4A",
                                        size: 18)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            let duration = FoliaFormatters.durationMs(song.durationMs)
            if !duration.isEmpty {
                Text(duration)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let onLike {
                Button { onLike() } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 17))
                        .foregroundStyle(isLiked ? Color(css: "#F26D8D") : .secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isLiked ? FoliaStrings.unlike : FoliaStrings.like)
            }

            Menu {
                if let onAddToQueue {
                    Button { onAddToQueue() } label: {
                        Label(FoliaStrings.addToQueue, systemImage: "plus")
                    }
                }
                if let onPlayNext {
                    Button { onPlayNext() } label: {
                        Label(FoliaStrings.playNext, systemImage: "forward.fill")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}
