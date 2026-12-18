import SwiftUI

// MARK: - 队列面板：拖拽排序 / 删除 / 插播 / 跳播

public struct QueuePanel: View {
    @EnvironmentObject private var playback: PlaybackBridge
    let onClose: () -> Void

    public init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 12) {
            header

            if playback.queue.isEmpty {
                StateView(.empty(title: FoliaStrings.queueEmpty,
                                 subtitle: FoliaStrings.queueEmptyText,
                                 systemImage: "list.bullet"))
            } else {
                List {
                    ForEach(Array(playback.queue.enumerated()), id: \.element.uid) { index, song in
                        queueRow(index: index, song: song)
                            .listRowBackground(GlassRowBackground { Color.clear })
                    }
                    .onMove { from, to in
                        guard let source = from.first else { return }
                        playback.moveInQueue(from: source, to: to)
                    }
                    .onDelete { indexSet in
                        indexSet.forEach { playback.removeFromQueue(at: $0) }
                    }
                }
                .listStyle(.plain)
            }
        }
        .padding(20)
        .foliaGlass(tier: .thin, cornerRadius: 20)
    }

    private var header: some View {
        HStack {
            Text(FoliaStrings.queue)
                .font(.headline)
            Text(FoliaFormatters.trackCount(playback.queue.count))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if !playback.queue.isEmpty {
                Button(role: .destructive) {
                    playback.clearQueue()
                } label: {
                    Label(FoliaStrings.clearQueue, systemImage: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
    }

    private func queueRow(index: Int, song: Song) -> some View {
        HStack(spacing: 12) {
            if index == playback.currentIndex {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(Color(css: "#8B7CF6"))
                    .frame(width: 20)
            } else {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
            }

            CoverArtView(url: song.coverUrl.flatMap(URL.init(string:)), size: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.body).lineLimit(1)
                Text(FoliaFormatters.songSubtitle(song))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                playback.insertNext([song])
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(FoliaStrings.playNext)
        }
        .contentShape(Rectangle())
        .onTapGesture { playback.jump(to: index) }
    }
}
