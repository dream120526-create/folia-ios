import SwiftUI

// MARK: - 歌曲缓存设置
// 缓存已用大小与清除按钮接播放内核 SongCacheStore.shared；上限持久化到 SettingsStore
//（audio.cacheLimitMB，0 = 不限制）。

public struct CacheSection: View {
    @ObservedObject private var cache = SongCacheStore.shared
    @State private var limitMB = SettingsStore.shared.value(AudioSettingsKeys.cacheLimitMB)

    private let presets: [(mb: Int, label: String)] = [
        (0, FoliaStrings.cacheUnlimited),
        (1024, "1 GB"),
        (5120, "5 GB"),
        (10240, "10 GB"),
        (20480, "20 GB")
    ]

    public init() {}

    public var body: some View {
        Picker(FoliaStrings.cacheLimit, selection: Binding(
            get: { limitMB },
            set: { limitMB = $0; SettingsStore.shared.set(AudioSettingsKeys.cacheLimitMB, $0) })) {
            ForEach(presets, id: \.mb) { preset in
                Text(preset.label).tag(preset.mb)
            }
        }

        HStack {
            Text(FoliaStrings.cacheUsed)
            Spacer()
            Text(FoliaFormatters.bytes(cache.usedBytes))
                .foregroundStyle(.secondary)
        }

        Button(role: .destructive) {
            Task { await cache.clear() }
        } label: {
            Label(FoliaStrings.cacheClear, systemImage: "trash")
        }
    }
}
