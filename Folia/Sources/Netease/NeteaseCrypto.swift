import Foundation
import CommonCrypto

// MARK: - 网易云 weapi / eapi 加密（对齐 Binaryify/NeteaseCloudMusicApi 公开协议）
//
// weapi：两轮 AES-128-CBC + RSA-PKCS1；eapi：AES-128-ECB，路径/正文/sign 三段式。
// 密钥与魔数来自上游公开协议，非账号凭据；账号凭据（Cookie/token）一律存 Keychain。
// RSA 为纯 Swift 大整数模幂实现，不依赖 Security 框架（避免模拟器 iOS 26 上 SecKey
// 构造/加密路径偶发宿主崩溃）。

enum NeteaseCrypto {

    // MARK: 固定常量（公开协议常量）

    static let weapiAESKey = "0CoJUm6Qyw8W8jud"
    static let weapiIV = "0102030405060708"
    static let eapiAESKey = "e82ckenh8dichen8"
    static let eapiSeparator = "-36cd479b6b5-"
    static let rsaModulusHex = "00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7"
    static let rsaExponentHex = "010001"

    // MARK: 摘要 / 对称加密

    static func md5Hex(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        _ = data.withUnsafeBytes { CC_MD5($0.baseAddress, CC_LONG(data.count), &digest) }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func aes128CBCEncrypt(data: Data, key: Data, iv: Data) -> Data? {
        aes128(operation: CCOperation(kCCEncrypt), ecb: false, data: data, key: key, iv: iv)
    }

    static func aes128ECBEncrypt(data: Data, key: Data) -> Data? {
        aes128(operation: CCOperation(kCCEncrypt), ecb: true, data: data, key: key, iv: Data())
    }

    static func aes128ECBDecrypt(hex: String) -> Data? {
        guard let cipher = Data(hexString: hex) else { return nil }
        return aes128(operation: CCOperation(kCCDecrypt), ecb: true, data: cipher, key: Data(eapiAESKey.utf8), iv: Data())
    }

    private static func aes128(operation: CCOperation, ecb: Bool, data: Data, key: Data, iv: Data) -> Data? {
        var cryptor: CCCryptorRef?
        let createStatus = key.withUnsafeBytes { kb in
            iv.withUnsafeBytes { ib in
                CCCryptorCreateWithMode(
                    operation,
                    CCMode(ecb ? kCCModeECB : kCCModeCBC),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCPadding(ccPKCS7Padding),
                    ib.baseAddress,
                    kb.baseAddress,
                    kb.count,
                    nil,
                    0,
                    0,
                    0,
                    &cryptor)
            }
        }
        guard createStatus == kCCSuccess, let cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }

        var out = Data(count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let outCount = out.count
        let updateStatus = data.withUnsafeBytes { bytes -> CCCryptorStatus in
            guard let inPtr = bytes.baseAddress else { return CCCryptorStatus(kCCParamError) }
            return out.withUnsafeMutableBytes { ob in
                guard let outPtr = ob.baseAddress else { return CCCryptorStatus(kCCParamError) }
                return CCCryptorUpdate(cryptor, inPtr, data.count, outPtr, outCount, &outLen)
            }
        }
        guard updateStatus == kCCSuccess else { return nil }

        var finalLen = 0
        let finalStatus = out.withUnsafeMutableBytes { ob -> CCCryptorStatus in
            guard let outPtr = ob.baseAddress else { return CCCryptorStatus(kCCParamError) }
            return CCCryptorFinal(cryptor, outPtr.advanced(by: outLen), outCount - outLen, &finalLen)
        }
        guard finalStatus == kCCSuccess else { return nil }
        out.removeLast(out.count - (outLen + finalLen))
        return out
    }

    // MARK: 随机 16 位会话密钥

    static func random16Secret() -> String {
        let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789"
        return String((0..<16).map { _ in alphabet.randomElement() ?? "a" })
    }

    // MARK: RSA（纯 Swift 大整数，PKCS#1 v1.5 填充）

    /// RSA 加密 16 位会话密钥，反转字节流后输出十六进制（weapi encSecKey）。
    /// 保持返回 String? 与既有调用签名不变。
    static func rsaEncryptReversedHex(_ plaintext: String) -> String? {
        let plain = Data(plaintext.utf8)
        guard plain.count == 16 else { return nil }
        // M = 反转后的 secret 字节（与上游 JS 大整数口径一致）。
        let message = Data(plain.reversed())

        let k = 128 // 1024-bit 模数字节长度
        let psLen = k - 3 - message.count
        var em = Data([0x00, 0x02])
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<psLen {
            var byte: UInt8 = 0
            repeat { byte = UInt8(rng.next() & 0xFF) } while byte == 0
            em.append(byte)
        }
        em.append(0x00)
        em.append(message)
        guard em.count == k else { return nil }

        guard let modulusBytes = Data(hexString: rsaModulusHex) else { return nil }
        let n = RSAUInt(bytesBE: modulusBytes)
        let base = RSAUInt(bytesBE: em)
        guard base < n else { return nil }

        let c = RSAUInt.modPow(base, 65537, n)
        let cipherBytes = c.bytesBE(count: k)
        return Data(cipherBytes.reversed()).hexString()
    }

    // MARK: weapi / eapi 打包

    /// 打包 weapi 请求：返回表单字段 params / encSecKey
    static func weapi(params: [String: Any]) -> (params: String, encSecKey: String)? {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: params, options: [.fragmentsAllowed]),
              let json = String(data: jsonData, encoding: .utf8) else { return nil }
        let secret = random16Secret()
        let iv = Data(weapiIV.utf8)
        guard let first = aes128CBCEncrypt(data: Data(json.utf8), key: Data(weapiAESKey.utf8), iv: iv),
              let second = aes128CBCEncrypt(data: first, key: Data(secret.utf8), iv: iv),
              let encSecKey = rsaEncryptReversedHex(secret) else { return nil }
        let encText = second.base64EncodedString()
        return (encText, encSecKey)
    }

    /// 打包 eapi 请求：返回十六进制大写的 params 表单字段
    static func eapiEncrypt(path: String, body: String) -> String? {
        let message = "nobody" + path + "use" + body + "md5forencrypt"
        let digest = md5Hex(message)
        let plain = path + eapiSeparator + body + eapiSeparator + digest
        guard let cipher = aes128ECBEncrypt(data: Data(plain.utf8), key: Data(eapiAESKey.utf8)) else { return nil }
        return cipher.hexString().uppercased()
    }

    /// 解包 eapi 响应：返回原始 JSON 正文（三段式中的第二段）
    static func eapiDecryptBody(hex: String) -> String? {
        guard let data = aes128ECBDecrypt(hex: hex) else { return nil }
        let plain = String(data: data, encoding: .utf8) ?? ""
        let parts = plain.components(separatedBy: eapiSeparator)
        guard parts.count >= 3 else { return nil }
        return parts[1]
    }
}

// MARK: - 纯 Swift 大整数（base 2^32，小端 limb，位级长除法取余）

private struct RSAUInt: Equatable {
    private static let base: UInt64 = 1 << 32

    var limbs: [UInt32]

    private init(trimming limbs: [UInt32]) {
        var l = limbs
        while l.last == 0 { l.removeLast() }
        self.limbs = l
    }

    static let zero = RSAUInt(trimming: [])
    static let one = RSAUInt(trimming: [1])

    init(bytesBE: Data) {
        var limbs: [UInt32] = []
        var i = bytesBE.count
        while i > 0 {
            let start = max(0, i - 4)
            var v: UInt32 = 0
            for b in bytesBE[start..<i] { v = (v << 8) | UInt32(b) }
            limbs.append(v)
            i = start
        }
        self.init(trimming: limbs)
    }

    var isZero: Bool { limbs.isEmpty }

    func bytesBE(count: Int) -> Data {
        var out = Data()
        for i in stride(from: limbs.count - 1, through: 0, by: -1) {
            var limb = limbs[i]
            var bytes: [UInt8] = []
            for _ in 0..<4 { bytes.append(UInt8(limb & 0xFF)); limb >>= 8 }
            bytes.reverse()
            out.append(contentsOf: bytes)
        }
        while out.first == 0, out.count > 1 { out.removeFirst() }
        while out.count < count { out.insert(0, at: 0) }
        if out.count > count { out.removeFirst(out.count - count) }
        return out
    }

    static func < (l: RSAUInt, r: RSAUInt) -> Bool {
        if l.limbs.count != r.limbs.count { return l.limbs.count < r.limbs.count }
        for i in stride(from: l.limbs.count - 1, through: 0, by: -1) {
            if l.limbs[i] != r.limbs[i] { return l.limbs[i] < r.limbs[i] }
        }
        return false
    }

    static func == (l: RSAUInt, r: RSAUInt) -> Bool { l.limbs == r.limbs }

    static func * (l: RSAUInt, r: RSAUInt) -> RSAUInt {
        if l.isZero || r.isZero { return .zero }
        var prod = [UInt64](repeating: 0, count: l.limbs.count + r.limbs.count + 1)
        for i in l.limbs.indices {
            var carry: UInt64 = 0
            for j in r.limbs.indices {
                let cur = prod[i + j] + UInt64(l.limbs[i]) * UInt64(r.limbs[j]) + carry
                prod[i + j] = cur & 0xFFFFFFFF
                carry = cur >> 32
            }
            var k = i + r.limbs.count
            while carry > 0 {
                let cur = prod[k] + carry
                prod[k] = cur & 0xFFFFFFFF
                carry = cur >> 32
                k += 1
            }
        }
        return RSAUInt(trimming: prod.map { UInt32($0) })
    }

    func mod(_ divisor: RSAUInt) -> RSAUInt {
        if self < divisor { return self }
        let v = divisor.limbs
        let top = limbs.last ?? 0
        let topBits = top.bitWidth - top.leadingZeroBitCount
        let hi = (limbs.count - 1) * 32 + topBits
        var r: [UInt32] = []
        for i in stride(from: hi, through: 0, by: -1) {
            r = RSAUInt.shl1(r)
            if RSAUInt.bit(self.limbs, i) != 0 {
                if r.isEmpty { r = [1] } else { r[0] |= 1 }
            }
            if !RSAUInt.lt(r, v) {
                r = RSAUInt.sub(r, v)
            }
        }
        return RSAUInt(trimming: r)
    }

    static func modPow(_ base: RSAUInt, _ exp: UInt32, _ mod: RSAUInt) -> RSAUInt {
        var result: RSAUInt = .one
        var b = base.mod(mod)
        var e = exp
        while e > 0 {
            if e & 1 != 0 { result = (result * b).mod(mod) }
            b = (b * b).mod(mod)
            e >>= 1
        }
        return result
    }

    // MARK: 位级运算辅助

    private static func shl1(_ limbs: [UInt32]) -> [UInt32] {
        var out = limbs
        var carry: UInt64 = 0
        for i in out.indices {
            let v = (UInt64(out[i]) << 1) | carry
            out[i] = UInt32(v & 0xFFFFFFFF)
            carry = v >> 32
        }
        if carry > 0 { out.append(UInt32(carry)) }
        return out
    }

    private static func sub(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var out = a
        var borrow: Int64 = 0
        for i in out.indices {
            let bi = i < b.count ? Int64(b[i]) : 0
            let diff = Int64(out[i]) - bi - borrow
            if diff < 0 {
                out[i] = UInt32(diff + Int64(base))
                borrow = 1
            } else {
                out[i] = UInt32(diff)
                borrow = 0
            }
        }
        return trim(out)
    }

    private static func lt(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        if a.count != b.count { return a.count < b.count }
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            if a[i] != b[i] { return a[i] < b[i] }
        }
        return false
    }

    private static func bit(_ limbs: [UInt32], _ i: Int) -> Int {
        if i / 32 >= limbs.count { return 0 }
        return Int((limbs[i / 32] >> UInt32(i % 32)) & 1)
    }

    private static func trim(_ limbs: [UInt32]) -> [UInt32] {
        var l = limbs
        while l.last == 0 { l.removeLast() }
        return l
    }
}

// MARK: - Data 十六进制辅助（内部使用）

extension Data {
    init?(hexString: String) {
        let chars = Array(hexString)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = Data()
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i]) + String(chars[i + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        self = bytes
    }

    func hexString() -> String { map { String(format: "%02x", $0) }.joined() }
}
