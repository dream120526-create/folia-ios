import Foundation
import CommonCrypto
import Security

// MARK: - 网易云 weapi / eapi 加密（对齐 Binaryify/NeteaseCloudMusicApi 公开协议）
//
// weapi：两轮 AES-128-CBC + RSA-PKCS1；eapi：AES-128-ECB，路径/正文/sign 三段式。
// 密钥与魔数来自上游公开协议，非账号凭据；账号凭据（Cookie/token）一律存 Keychain。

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
        let updateStatus = data.withUnsafeBytes { bytes in
            out.withUnsafeMutableBytes { ob in
                CCCryptorUpdate(cryptor, bytes.baseAddress, data.count,
                                ob.baseAddress, outCount, &outLen)
            }
        }
        guard updateStatus == kCCSuccess else { return nil }

        var finalLen = 0
        let finalStatus = out.withUnsafeMutableBytes { ob in
            CCCryptorFinal(cryptor, ob.baseAddress?.advanced(by: outLen),
                            outCount - outLen, &finalLen)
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

    // MARK: RSA（Security 框架，PKCS#1 v1.5 填充）

    private static func rsaPublicKey() -> SecKey? {
        guard let modulus = Data(hexString: rsaModulusHex),
              let exponent = Data(hexString: rsaExponentHex) else { return nil }
        let modulusDER = derInteger(modulus)
        let exponentDER = derInteger(exponent)
        let rsaPublicKeyDER = derSequence(modulusDER + exponentDER)
        // AlgorithmIdentifier: OID rsaEncryption (1.2.840.113549.1.1.1) + NULL
        let algOID = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
        let alg = derSequence(algOID + Data([0x05, 0x00]))
        let bitString = derTLV(0x03, Data([0x00]) + rsaPublicKeyDER)
        let spki = derSequence(alg + bitString)
        var error: Unmanaged<CFError>?
        return SecKeyCreateWithData(spki as CFData,
                                    [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                     kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary,
                                    &error)
    }

    /// RSA 加密后反转字节流并输出十六进制（weapi encSecKey）
    static func rsaEncryptReversedHex(_ plaintext: String) -> String? {
        guard let key = rsaPublicKey() else { return nil }
        let plain = Data(plaintext.utf8)
        var error: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, plain as CFData, &error) else { return nil }
        let cipherData = cipher as Data
        return Data(cipherData.reversed()).hexString()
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

    // MARK: DER 编码（仅服务于上面的 RSA 公钥构造）

    private static func derTLV(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 128 {
            length.append(UInt8(content.count))
        } else {
            var len = content.count
            var bytes: [UInt8] = []
            while len > 0 { bytes.insert(UInt8(len & 0xFF), at: 0); len >>= 8 }
            length.append(UInt8(0x80 | UInt8(bytes.count)))
            length.append(contentsOf: bytes)
        }
        return Data([tag]) + length + content
    }

    private static func derSequence(_ content: Data) -> Data { derTLV(0x30, content) }

    private static func derInteger(_ value: Data) -> Data {
        var bytes = value
        while bytes.first == 0 { bytes.removeFirst() }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return derTLV(0x02, bytes)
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
