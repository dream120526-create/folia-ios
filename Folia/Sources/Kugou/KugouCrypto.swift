import Foundation

// MARK: - 酷狗签名/设备标识（移植 KuGouMusicApi v1.6.0 util/helper.js + config.json）
// 平台：lite（概念版），appid=3116，clientver=11440，salt=LnT6xpN3khm36zse0QzvmgTZ3waWdRSA。
// 签名全部基于 MD5；不引第三方库。

enum KugouCrypto {

    static let liteAppid = "3116"
    static let liteClientver = "11440"
    static let liteSalt = "LnT6xpN3khm36zse0QzvmgTZ3waWdRSA"
    static let webSalt = "NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt"

    /// Android 签名：md5(salt + 排序后 key=value 拼接 + body + salt)。
    static func androidSignature(params: [String: String], body: String) -> String {
        let sorted = params.keys.sorted().map { key in
            "\(key)=\(params[key] ?? "")"
        }.joined()
        return SourceCrypto.md5Hex("\(liteSalt)\(sorted)\(body)\(liteSalt)")
    }

    /// Web 签名（扫码登录接口用）。
    static func webSignature(params: [String: String]) -> String {
        let sorted = params.keys.sorted().map { key in
            "\(key)=\(params[key] ?? "")"
        }.joined()
        return SourceCrypto.md5Hex("\(webSalt)\(sorted)\(webSalt)")
    }

    /// 匿名安卓搜索签名（对齐 buildKugouAnonymousSearch）。
    static func anonymousSearchSignature(params: [String: String], now: Date) -> String {
        let sorted = params.keys.sorted().map { key in
            "\(key)=\(params[key] ?? "")"
        }.joined()
        return SourceCrypto.md5Hex("\(liteSalt)\(sorted)\(liteSalt)")
    }

    /// song_url 的 key（lite 盐 185672dd...）。
    static func trackKey(hash: String, mid: String, userid: String, appid: String) -> String {
        SourceCrypto.md5Hex("\(hash)185672dd44712f60bb1736df5a377e82\(appid)\(mid)\(userid)")
    }

    /// 设备 mid：md5(时间戳) 十六进制串；dfid 随机 24 位。
    static func freshMid() -> String {
        SourceCrypto.md5Hex(String(Int(Date().timeIntervalSince1970 * 1000)))
    }

    static func freshDfid() -> String {
        SourceCrypto.randomString(24)
    }
}
