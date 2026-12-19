import XCTest
@testable import Folia

/// 加密 / 摘要 / 签名函数单测：网易云 weapi/eapi、波点签名与歌词解码、Spotify PKCE。
final class SourcesBCryptoTests: XCTestCase {

    // MARK: 网易云

    func testNeteaseMD5Vectors() {
        XCTAssertEqual(NeteaseCrypto.md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(NeteaseCrypto.md5Hex("test"), "098f6bcd4621d373cade4e832627b4f6")
    }

    func testNeteaseEapiRoundTrip() throws {
        let path = "/api/song/url"
        let body = #"{"ids":["33897262"],"level":"higher"}"#
        guard let hex = NeteaseCrypto.eapiEncrypt(path: path, body: body) else {
            return XCTFail("eapi 加密失败")
        }
        // 大写十六进制；解包回原始正文（三段式第二段）
        XCTAssertEqual(hex, hex.uppercased())
        XCTAssertNotNil(hex.first { $0.isHexDigit })
        let decoded = NeteaseCrypto.eapiDecryptBody(hex: hex)
        XCTAssertEqual(decoded, body)
    }

    func testNeteaseWeapiPack() throws {
        let params: [String: Any] = ["s": "test", "type": 1, "limit": 20]
        guard let packed = NeteaseCrypto.weapi(params: params) else {
            return XCTFail("weapi 打包失败")
        }
        XCTAssertFalse(packed.params.isEmpty)
        XCTAssertFalse(packed.encSecKey.isEmpty)
        // params 是 base64；应能解码出非空数据
        let decoded = try XCTUnwrap(Data(base64Encoded: packed.params))
        XCTAssertFalse(decoded.isEmpty)
        // encSecKey：128 字节大端 RSA 密文的十六进制（左补零），恰 256 字符、全 hex
        XCTAssertEqual(packed.encSecKey.count, 256)
        packed.encSecKey.forEach { XCTAssertTrue($0.isHexDigit) }
    }

    func testNeteaseRsaEncryptShape() {
        // 裸 RSA（无填充，对齐真实 weapi）：同输入确定同输出；不同输入输出不同；恒 256 hex。
        guard let a = NeteaseCrypto.rsaEncryptReversedHex("abcdefghijklmnop"),
              let b = NeteaseCrypto.rsaEncryptReversedHex("abcdefghijklmnop"),
              let c = NeteaseCrypto.rsaEncryptReversedHex("ponmlkjihgfedcba") else {
            return XCTFail("RSA 加密失败")
        }
        for enc in [a, b, c] {
            XCTAssertEqual(enc.count, 256)
            enc.forEach { XCTAssertTrue($0.isHexDigit) }
        }
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        // 已知答案向量（secret "abcdefghijklmnop"，独立 Python pow(m, 65537, n) 复算）：防 RSAUInt 算术回归。
        XCTAssertEqual(a, "d15a1683c992095d0c234c19966605c5c5964911268bbeda8cb8d08d834913e59d53b32358903a121b5fca784c1f5ae44951fd02524df58ecc98e52cc7cf8689b42c2e93ddf05b0592512d87f5960467e2f086c018849d76014d323500e30f13ef4cafbb0cf5a66731a3f1776c75ca35d0062dac70a3e33245afabcf47938487")
    }

    func testNeteaseCryptoConstants() {
        XCTAssertEqual(NeteaseCrypto.weapiAESKey.count, 16)
        XCTAssertEqual(NeteaseCrypto.eapiAESKey.count, 16)
        XCTAssertEqual(NeteaseCrypto.rsaExponentHex, "010001")
        XCTAssertFalse(NeteaseCrypto.rsaModulusHex.isEmpty)
    }

    // MARK: 波点

    func testBodianMD5Vector() {
        XCTAssertEqual(BodianCrypto.md5Hex("test"), "098f6bcd4621d373cade4e832627b4f6")
    }

    func testBodianSignQueryDeterministic() {
        let path = "/api/service/music/info"
        let params = ["musicId": "123456", "uid": "-1"]
        let sign1 = BodianCrypto.signQuery(path: path, params: params, body: "")
        let sign2 = BodianCrypto.signQuery(path: path, params: params, body: "")
        XCTAssertEqual(sign1, sign2)
        XCTAssertEqual(sign1.count, 32)
        // body 改变签名
        let sign3 = BodianCrypto.signQuery(path: path, params: params, body: #"{"musicId":123456}"#)
        XCTAssertNotEqual(sign1, sign3)
    }

    func testBodianPlainLyricsStripsMarks() {
        let raw = #"[kuwo:24]你<100,200>好<300,400>世<500,600>界"#
        let plain = BodianCrypto.plainLyrics(raw)
        XCTAssertFalse(plain.contains("kuwo"))
        XCTAssertFalse(plain.contains("<"))
        XCTAssertEqual(plain, "你好世界")
    }

    func testBodianWordTimingDecodes() {
        // kuwo 标记为八进制 factors；31(八进制)=25(十进制)，起止因子均非零
        let raw = #"[kuwo:31]你<100,120>好<130,150>"#
        guard let decoded = BodianCrypto.decodeWordTiming(raw) else {
            return XCTFail("词级时间解码失败")
        }
        XCTAssertFalse(decoded.contains("kuwo"))
        XCTAssertTrue(decoded.contains("<"))
    }

    // MARK: Spotify PKCE（RFC 7636 Appendix B 向量）

    func testSpotifyPKCEChallengeVector() {
        // RFC 7636 Appendix B 向量
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = SpotifyPKCE.challenge(verifier: verifier)
        XCTAssertEqual(challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testSpotifyPKCEBase64urlAlphabet() {
        let raw = Data([0xFB, 0xFF, 0xBF, 0x00, 0x11])
        let encoded = SpotifyPKCE.base64url(raw)
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("/"))
        XCTAssertFalse(encoded.contains("="))
        XCTAssertTrue(encoded.contains("-") || encoded.contains("_"))
    }

    // MARK: Spotify AES-128-CTR 计数器 / 解密往返

    func testSpotifyCTRBlockOffsetZero() {
        let iv = SpotifyConstants.audioIVHex
        let block = SpotifyAudioCipher.ctrBlock(at: 0)
        XCTAssertEqual(block.map { String(format: "%02x", $0) }.joined(), iv)
    }

    func testSpotifyCTRBlockCarriesAcrossBlocks() {
        // 偏移 16 字节：carry=1，末字节 0x93 + 1 = 0x94，无借位。
        let block = SpotifyAudioCipher.ctrBlock(at: 16)
        XCTAssertEqual(block.last, 0x94)
        XCTAssertEqual(block.first, 0x72)
    }

    func testSpotifyCipherRoundTrip() throws {
        // AES-128-CTR：解密自身即加密；往返应还原明文。
        let keyHex = "0123456789abcdef0123456789abcdef"
        guard let key = SpotifyAudioCipher.keyBytes(hex: keyHex) else {
            return XCTFail("密钥长度应为 16 字节")
        }
        let plain = Data((0..<32).map { UInt8($0 % 256) })
        let cipher = try XCTUnwrap(SpotifyAudioCipher.decrypt(key: key, offset: 0, bytes: plain))
        let restored = try XCTUnwrap(SpotifyAudioCipher.decrypt(key: key, offset: 0, bytes: cipher))
        XCTAssertEqual(restored, plain)
    }

    func testSpotifyCipherRejectsBadKey() {
        XCTAssertNil(SpotifyAudioCipher.keyBytes(hex: "short"))
        XCTAssertNil(SpotifyAudioCipher.keyBytes(hex: String(repeating: "a", count: 30)))
    }
}
