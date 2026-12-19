import Foundation
import CommonCrypto

#if canImport(CSpotifyBridge)
import CSpotifyBridge
#endif

// MARK: - Spotify 播放桥（Rust librespot 桥接 C ABI）+ AES-128-CTR 解密 + Range 取流
// 桥由另一代理在 native/librespot-bridge/ 构建，本目录不改动。C ABI 固定：
//   folia_sp_init(oauth_token) -> Int32
//   folia_sp_resolve(track_id, quality 0=160/1=320) -> JSON C 串 {"url","key"(hex),"size"} 或 {"error"}
//   folia_sp_free
//   folia_sp_shutdown
// 模拟器/无模块时 playback 报 notAvailable 并说明。
//
// 注：桥 JSON 目前未带 format 字段（见 spotify-bridge.md R6）；本侧默认按 Ogg Vorbis 处理，
// 首块探测出 OggS 帧头后跳过开头 167 字节 Spotify 自有页。

enum SpotifyAudioFormat {
    static let ogg = "OGG_VORBIS"
    static let mp3 = "MP3"

    static func mimeType(_ format: String) -> String {
        format == mp3 ? "audio/mpeg" : "audio/ogg"
    }

    static func leadBytes(_ format: String) -> Int {
        format == mp3 ? 0 : SpotifyConstants.oggLeadBytes
    }
}

/// 一次解析结果：CDN 地址 + AES-128 密钥 + 尺寸 + 格式；10 分钟时效。
struct SpotifyAudioEntry {
    let trackId: String
    let url: String
    let key: Data
    let size: Int?
    let format: String
    let bitrateKbps: Int
    let locatedAt: Date

    var expired: Bool {
        Date().timeIntervalSince(locatedAt) * 1000 > Double(SpotifyConstants.fileTTLMs)
    }

    var mimeType: String { SpotifyAudioFormat.mimeType(format) }
    var skipBytes: Int { SpotifyAudioFormat.leadBytes(format) }
}

/// AES-128-CTR 解密（对齐上游 audio.cjs：固定 IV、计数器可从任意字节偏移起算、先对齐到块边界）。
enum SpotifyAudioCipher {

    static func keyBytes(hex: String) -> Data? {
        guard let bytes = SourceCrypto.hexToBytes(hex), bytes.count == kCCKeySizeAES128 else { return nil }
        return Data(bytes)
    }

    /// 偏移 `offset` 字节处的计数器块（16 字节）：IV 为基，carry 按块进位。
    static func ctrBlock(at offset: Int) -> [UInt8] {
        let iv = [UInt8](hex: SpotifyConstants.audioIVHex)
        var block = iv
        var carry = offset / 16
        for i in stride(from: 15, through: 0, by: -1) {
            let sum = Int(block[i]) + carry % 256
            block[i] = UInt8(sum % 256)
            carry = carry / 256 + sum / 256
        }
        return block
    }

    /// 解密 `bytes`（从文件偏移 `offset` 起）。失败返回 nil。
    static func decrypt(key: Data, offset: Int, bytes: Data) -> Data? {
        guard key.count == kCCKeySizeAES128, !bytes.isEmpty else { return nil }
        let ctr = ctrBlock(at: offset)
        var cryptor: CCCryptorRef?
        let createStatus = key.withUnsafeBytes { keyPtr in
            ctr.withUnsafeBytes { ivPtr in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCPadding(ccNoPadding),
                    ivPtr.baseAddress,
                    keyPtr.baseAddress,
                    keyPtr.count,
                    nil,
                    0,
                    0,
                    0,
                    &cryptor)
            }
        }
        guard createStatus == kCCSuccess, let cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }

        // 对齐到块边界：先丢弃 offset % 16 个伪字节，再解真实数据。
        let align = offset % 16
        if align > 0 {
            var drop = Data(count: align)
            var outDrop = Data(count: align)
            var outMoved = 0
            let dropCount = drop.count
            let outDropCount = outDrop.count
            let dropStatus = drop.withUnsafeMutableBytes { dropPtr -> CCCryptorStatus in
                guard let inPtr = dropPtr.baseAddress else { return CCCryptorStatus(kCCParamError) }
                return outDrop.withUnsafeMutableBytes { outPtr in
                    guard let outPtr = outPtr.baseAddress else { return CCCryptorStatus(kCCParamError) }
                    return CCCryptorUpdate(cryptor, inPtr, dropCount, outPtr, outDropCount, &outMoved)
                }
            }
            guard dropStatus == kCCSuccess else { return nil }
        }

        var output = Data(count: bytes.count)
        var moved = 0
        let outputCount = output.count
        let updateStatus = bytes.withUnsafeBytes { src -> CCCryptorStatus in
            guard let inPtr = src.baseAddress else { return CCCryptorStatus(kCCParamError) }
            return output.withUnsafeMutableBytes { dst in
                guard let outPtr = dst.baseAddress else { return CCCryptorStatus(kCCParamError) }
                return CCCryptorUpdate(cryptor, inPtr, bytes.count, outPtr, outputCount, &moved)
            }
        }
        guard updateStatus == kCCSuccess else { return nil }
        return output.prefix(moved)
    }
}

/// 播放桥解析器：初始化/取址/缓存条目/释放。CDN 地址 10 分钟时效；401/403/404/410 重新 resolve。
@MainActor
final class SpotifyAudioResolver {
    static let shared = SpotifyAudioResolver()

    private var entry: SpotifyAudioEntry?
    private var resolvedKey: String?
    #if canImport(CSpotifyBridge)
    private var bridgeReady = false
    #endif

    /// 当前环境是否编译进了 librespot 桥。
    nonisolated static func available() -> Bool {
        #if canImport(CSpotifyBridge)
        return true
        #else
        return false
        #endif
    }

    private init() {}

    func prepare(token: String) throws {
        #if canImport(CSpotifyBridge)
        guard !bridgeReady else { return }
        let status = token.withCString { folia_sp_init($0) }
        guard status == 0 else {
            throw SourceError(.notAvailable, "Spotify 播放桥初始化失败（code \(status)）")
        }
        bridgeReady = true
        #else
        throw Self.unavailableError()
        #endif
    }

    /// 取一条解析结果；曲目/档位变更或条目过期时重新 resolve。
    func resolve(trackId: String, quality: AudioQuality) throws -> SpotifyAudioEntry {
        #if canImport(CSpotifyBridge)
        if let entry, resolvedKey == "\(trackId)|\(quality)", !entry.expired { return entry }
        let qualityCode: Int32 = quality == .low128 ? 0 : 1
        let bitrate = SpotifyConstants.bitrates[quality] ?? 160
        let cString = trackId.withCString { folia_sp_resolve($0, qualityCode) }
        guard let cString else {
            throw SourceError(.notAvailable, "Spotify 未返回音频地址")
        }
        defer { folia_sp_free(cString) }
        guard let jsonText = String(validatingUTF8: cString) else {
            throw SourceError(.invalidResponse, "Spotify 音频地址响应非 UTF-8")
        }
        let object = (try? JSONSerialization.jsonObject(with: Data(jsonText.utf8))) as? [String: Any] ?? [:]
        if let error = object["error"] as? String, !error.isEmpty {
            throw Self.classifyBridgeError(error)
        }
        guard let url = object["url"] as? String, !url.isEmpty,
              let keyHex = object["key"] as? String,
              let key = SpotifyAudioCipher.keyBytes(hex: keyHex) else {
            throw SourceError(.notAvailable, "Spotify 音频地址缺少密钥或地址")
        }
        let size = (object["size"] as? NSNumber)?.intValue
        // 桥 JSON 暂未带 format（R6）：默认 Ogg Vorbis，首块探测后修正。
        let made = SpotifyAudioEntry(
            trackId: trackId, url: url, key: key, size: size,
            format: SpotifyAudioFormat.ogg, bitrateKbps: bitrate, locatedAt: Date())
        self.entry = made
        self.resolvedKey = "\(trackId)|\(quality)"
        return made
        #else
        throw Self.unavailableError()
        #endif
    }

    /// 桥答复的不可播/不可用分类（对齐上游 audio.cjs locate 失败语义）。
    nonisolated static func classifyBridgeError(_ message: String) -> SourceError {
        let lower = message.lowercased()
        let notPlayable = [
            "track is unavailable", "no audio files available", "failed to load audio item",
            "premium", "restricted", "unavailable", "not available", "drm",
        ].contains { lower.contains($0) }
        // 桥返回的业务失败（会员/版权/DRM/内部错误）不是用户网络差。
        return SourceError(notPlayable ? .notAvailable : .unknown, "Spotify 播放失败: \(message)")
    }

    nonisolated static func unavailableError() -> SourceError {
        SourceError(.notAvailable, "Spotify 播放桥未编译进当前环境；目录/登录可用，音频流需原生 librespot 桥")
    }

    func release() {
        entry = nil
        resolvedKey = nil
        #if canImport(CSpotifyBridge)
        folia_sp_shutdown()
        bridgeReady = false
        #endif
    }
}

/// 取流侧辅助：按 Range 向 CDN 请求 → AES-128-CTR 解密（偏移对齐）。
///
/// 说明：AVAssetResourceLoader 自定义 scheme 的注册属 Core Playback 集成；本批只交付可复用的
/// Range 取流/解密逻辑。401/403/404/410 由调用方判断后重新 resolve；206 与 Content-Range 起始
/// 必须匹配请求起始（对齐上游 audio.cjs 校验）。
enum SpotifyAudioLoader {
    private static let session = HTTPSession(name: "spotify-audio")

    /// 退出登录时清掉音频 CDN 取流会话 Cookie 罐。
    static func clearSession() {
        session.clearCookies()
    }

    /// 拉取并解密 `[start, end)` 字节区间；返回解密后的明文片段。
    static func loadRange(entry: SpotifyAudioEntry, start: Int, end: Int) async throws -> Data {
        guard let url = URL(string: entry.url) else {
            throw SourceError(.invalidResponse, "Spotify 音频地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        request.timeoutInterval = 15

        let response: HTTPResponse
        do {
            response = try await awaitSession(request)
        } catch let http as HTTPError {
            throw SpotifyClient.mapHTTPError(http, operation: "Spotify 音频片段")
        } catch {
            throw SourceError.transport(error, message: "Spotify 音频片段网络错误：\(error.localizedDescription)")
        }

        guard response.statusCode == 206 else {
            throw SourceError(.notAvailable, "Spotify CDN 未接受 Range 请求（HTTP \(response.statusCode)）")
        }
        if let range = response.headers["Content-Range"] ?? response.headers["content-range"],
           let lower = range.range(of: "(\\d+)", options: .regularExpression) {
            let startHeader = Int(range[lower]) ?? 0
            guard startHeader == start else {
                throw SourceError(.invalidResponse, "Spotify CDN 返回区间起始与请求不符")
            }
        }

        guard let plain = SpotifyAudioCipher.decrypt(key: entry.key, offset: start, bytes: response.data) else {
            throw SourceError(.invalidResponse, "Spotify 音频解密失败")
        }
        return plain
    }

    private static func awaitSession(_ request: URLRequest) async throws -> HTTPResponse {
        guard let url = request.url else {
            throw SourceError(.invalidResponse, "Spotify 音频地址无效")
        }
        return try await session.request(request.httpMethod ?? "GET", url.absoluteString,
                                         headers: request.allHTTPHeaderFields ?? [:], body: request.httpBody)
    }
}

private extension Array where Element == UInt8 {
    init(hex: String) {
        self = SourceCrypto.hexToBytes(hex) ?? []
    }
}
