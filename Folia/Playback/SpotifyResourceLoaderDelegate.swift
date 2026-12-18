import Foundation
import AVFoundation

// MARK: - Spotify 自定义 scheme 资源加载代理
// scheme 约定：folia-spotify://audio/<trackId>?quality=<rawValue>
// AVAssetResourceLoader 拦截该 scheme：解析条目（过期/曲目/档位变化由 Resolver 重解析），
// 按 Range 转 SpotifyAudioLoader 取流并 AES-128-CTR 解密；其余 scheme 不经过本代理。

final class SpotifyResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate {

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        Task { await handle(loadingRequest) }
        return true
    }

    private func handle(_ request: AVAssetResourceLoadingRequest) async {
        guard let url = request.request.url,
              let trackId = Self.trackId(url: url),
              let quality = Self.quality(url: url) else {
            request.finishLoading(with: SourceError(.invalidResponse, "Spotify 音频地址解析失败"))
            return
        }

        do {
            // Resolver 为 @MainActor；条目过期/换曲/换档位时内部重解析。
            let entry = try await MainActor.run { try SpotifyAudioResolver.shared.resolve(trackId: trackId, quality: quality) }

            if let info = request.contentInformationRequest {
                info.contentType = entry.mimeType
                info.contentLength = Int64(entry.size ?? 0)
                info.isByteRangeAccessSupported = true
            }

            if let dataRequest = request.dataRequest {
                let start = Int(dataRequest.requestedOffset)
                var end = start + dataRequest.requestedLength
                if let size = entry.size, end > size { end = size }
                guard end > start else {
                    request.finishLoading()
                    return
                }
                let data = try await SpotifyAudioLoader.loadRange(entry: entry, start: start, end: end)
                dataRequest.respond(with: data)
            }
            request.finishLoading()
        } catch {
            request.finishLoading(with: error)
        }
    }

    // MARK: - URL 解析

    private static func trackId(url: URL) -> String? {
        // 路径形如 /audio/<trackId>，取最后一段。
        let components = url.pathComponents
        guard components.count >= 3, components[1] == "audio" else { return nil }
        return components.last
    }

    private static func quality(url: URL) -> AudioQuality? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let raw = items.first(where: { $0.name == "quality" })?.value,
              let quality = AudioQuality(rawValue: raw) else { return nil }
        return quality
    }
}
