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
    /// 已启用且已登录就绪的音源：歌单/收藏/曲库这类账号数据聚合只看它们，
    /// 避免把另一批未登录音源的 authRequired 误显示成「登录已过期」。
    public var accountReadySources: [AudioSource] {
        env.sources.enabledSources.filter { $0.availability == .ready }
    }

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

/// 多音源并发聚合：所有请求同时发出、按原音源顺序返回结果。
/// 过去逐音源串行 await，一个未登录/超时音源就会把整页拖到 15 秒；改成并发后整页耗时等于最慢的单个请求。
@MainActor
enum SourceAggregation {
    static func collect<T: Sendable>(
        sources: [AudioSource],
        operation: @escaping (AudioSource) async throws -> T
    ) async -> [Result<T, Error>] {
        guard !sources.isEmpty else { return [] }
        let tasks: [Task<Result<T, Error>, Never>] = sources.map { source in
            Task {
                do { return .success(try await operation(source)) }
                catch { return .failure(error) }
            }
        }
        var results: [Result<T, Error>] = []
        results.reserveCapacity(tasks.count)
        for task in tasks { results.append(await task.value) }
        return results
    }
}
