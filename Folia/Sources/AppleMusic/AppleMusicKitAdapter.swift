import Foundation
#if canImport(MusicKit)
import MusicKit
#endif

/// MusicKit 通道适配器。
/// - `#if canImport(MusicKit)` 门禁：编译期无 MusicKit（macOS Catalyst 以外的非 Apple 平台）时类型仍可用但能力关闭。
/// - 运行时由 `MusicAuthorization` 检测授权；未授权不启用该通道。
/// - 播放走 `ApplicationMusicPlayer`；Apple DRM 曲目不对外暴露音频直链（契约 audioStream 如实记录）。
@MainActor
final class AppleMusicKitAdapter {
    static let shared = AppleMusicKitAdapter()

    private init() {}

    #if canImport(MusicKit)
    var isAuthorized: Bool {
        if #available(iOS 16.0, *) { return MusicAuthorization.currentStatus == .authorized }
        return false
    }

    var authorizationStatus: String {
        if #available(iOS 16.0, *) { return String(describing: MusicAuthorization.currentStatus) }
        return "unavailable"
    }

    func requestAuthorization() async {
        guard #available(iOS 16.0, *) else { return }
        _ = await MusicAuthorization.request()
    }

    /// 用目录 catalogId 入队并播放（MusicKit 内部处理 DRM 与授权校验）。
    func play(catalogId: String) async throws {
        guard #available(iOS 16.0, *) else {
            throw SourceError(.notAvailable, "当前系统版本不支持 MusicKit")
        }
        let request = MusicCatalogResourceRequest<MusicKit.Song>(matching: \MusicKit.SongFilter.id, equalTo: MusicItemID(catalogId))
        let response: MusicCatalogResourceResponse<MusicKit.Song>
        do {
            response = try await request.response()
        } catch {
            throw SourceError.transport(error, message: "MusicKit 目录请求失败: \(error.localizedDescription)")
        }
        guard let song = response.items.first else {
            throw SourceError(.invalidResponse, "MusicKit 未取到曲目 \(catalogId)")
        }
        do {
            ApplicationMusicPlayer.shared.queue = [song]
            try await ApplicationMusicPlayer.shared.play()
        } catch {
            throw SourceError(.invalidResponse, "MusicKit 播放失败: \(error.localizedDescription)")
        }
    }
    #else
    var isAuthorized: Bool { false }
    var authorizationStatus: String { "no-musickit" }
    func requestAuthorization() async {}
    func play(catalogId: String) async throws {
        throw SourceError(.notAvailable, "当前环境不支持 MusicKit")
    }
    #endif
}
