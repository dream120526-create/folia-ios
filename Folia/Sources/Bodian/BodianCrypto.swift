import Foundation
import CommonCrypto

// MARK: - 波点（Kuwo 协议）签名 / 摘要 / 歌词解码
// 对齐 Mintcolour/bodian-music-api 公开实现：查询串按字符排序拼种子，MD5 得 sign；
// 歌词为 AWLRC（逐字对 `<start,duration>`），由 LyricTextParser 统一解析。

enum BodianCrypto {

    static func md5Hex(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        _ = data.withUnsafeBytes { CC_MD5($0.baseAddress, CC_LONG(data.count), &digest) }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 波点桌面签名：seed = "kuwotest" + 查询串字母数字排序；body 非空时追加 md5(body+"kuwotest")；sign = md5(seed+path)
    static func signQuery(path: String, params: [String: String], body: String) -> String {
        let query = params.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let sorted = query.filter { $0.isLetter || $0.isNumber }.sorted()
        var seed = "kuwotest" + String(sorted)
        if !body.isEmpty { seed += md5Hex(body + "kuwotest") }
        return md5Hex(seed + path)
    }

    /// 生成并持久化设备标识（32 位小写十六进制），与会话凭据一起存 Keychain。
    static func deviceId() -> String {
        if let saved = Keychain.get("bodian.deviceId"), saved.count == 32 { return saved }
        let bytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        Keychain.set(hex, for: "bodian.deviceId")
        return hex
    }

    /// AWLRC 逐字时间对解码（对齐 lyrics.cjs decodeBodianWordTiming）。
    /// 输入原始歌词正文；返回去 kuwo 标记、换算成毫秒的逐字文本；无逐字对时返回 nil。
    static func decodeWordTiming(_ content: String) -> String? {
        guard content.range(of: "<-?\\d+,-?\\d+>", options: .regularExpression) != nil else { return nil }
        var factors = 11
        if let regex = try? NSRegularExpression(pattern: "\\[kuwo:([0-7]+)"),
           let match = regex.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
           let capture = Range(match.range(at: 1), in: content) {
            factors = Int(String(content[capture]), radix: 8) ?? 11
        }
        let startFactor = factors / 10
        let durationFactor = factors % 10
        guard startFactor != 0, durationFactor != 0 else { return nil }
        let cleaned = content
            .replacingOccurrences(of: "\\[kuwo:[^\\]]*\\]", with: "", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: "<(-?\\d+),(-?\\d+)>") else { return nil }
        var result = cleaned
        for match in regex.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)).reversed() {
            guard let wholeRange = Range(match.range, in: result),
                  let lRange = Range(match.range(at: 1), in: result),
                  let rRange = Range(match.range(at: 2), in: result) else { continue }
            let left = Int(result[lRange]) ?? 0
            let right = Int(result[rRange]) ?? 0
            let start = Int(abs(Double(left + right) / (2.0 * Double(startFactor))))
            let duration = Int(abs(Double(left - right) / (2.0 * Double(durationFactor))))
            result.replaceSubrange(wholeRange, with: "<\(start),\(duration)>")
        }
        return result
    }

    /// 纯行歌词：剥离所有逐字对与 kuwo 标记。
    static func plainLyrics(_ content: String) -> String {
        content
            .replacingOccurrences(of: "<-?\\d+,-?\\d+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\[kuwo:[^\\]]*\\]", with: "", options: .regularExpression)
    }
}

extension Data {
    init?(hexStringB: String) {
        let chars = Array(hexStringB)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = Data()
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i]) + String(chars[i + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        self = bytes
    }
}
