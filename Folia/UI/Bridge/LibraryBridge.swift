import Foundation
import Combine
import SwiftUI

// MARK: - 曲库外观桥
// 本地曲库：转发本地音源模块提供的 LocalLibraryStore（songs 发布 / importFiles(urls:) async / rescan()）。
// 在线音源：从 SourceRegistry 取启用音源，供曲库页聚合歌单、专辑、歌手。

@MainActor
public final class LibraryBridge: ObservableObject {

    private let env = AppEnvironment.shared
    /// 本地音源模块提供的本地曲库存储；成员契约见任务书（songs / importFiles(urls:) / rescan()）。
    public let local: LocalLibraryStore

    public init(local: LocalLibraryStore? = nil) {
        self.local = local ?? LocalLibraryStore()
    }

    public var localSongs: [Song] { local.songs }

    public var sources: [AudioSource] { env.sources.sources }
    public var enabledSources: [AudioSource] { env.sources.enabledSources }

    /// 选文件后导入本地曲库。
    public func importFiles(urls: [URL]) async {
        await local.importFiles(urls: urls)
    }

    /// 重新扫描本地曲库。
    public func rescanLocal() {
        local.rescan()
    }

    // MARK: 在线聚合（按音源能力调用；未启用/不支持的音源在页面层过滤）

    public func userPlaylists(for source: AudioSource) async throws -> [PlaylistSummary] {
        try await source.userPlaylists()
    }

    public func favoriteSongs(for source: AudioSource) async throws -> [Song] {
        try await source.favoriteSongs()
    }

    public func dailyRecommendations(for source: AudioSource) async throws -> [Song] {
        try await source.dailyRecommendations()
    }
}
