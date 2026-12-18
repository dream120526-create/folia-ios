import XCTest
import Compression
@testable import Folia

// MARK: - 加密 / 解密单测：MD5/SHA256、KRC、QRC 固定向量

final class SourcesACryptoTests: XCTestCase {

    func testMD5KnownVector() {
        XCTAssertEqual(SourceCrypto.md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(SourceCrypto.md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e")
    }

    func testSHA256KnownVector() {
        XCTAssertEqual(
            SourceCrypto.sha256Hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testHexToBytes() {
        XCTAssertEqual(SourceCrypto.hexToBytes("4c44fa") ?? [], [0x4c, 0x44, 0xfa])
        XCTAssertNil(SourceCrypto.hexToBytes("abc"))
        XCTAssertNil(SourceCrypto.hexToBytes("zz"))
    }

    func testKRCRoundTrip() throws {
        let plain = "[00:10.00]Hello Kugou KRC lyrics"
        let compressed = try XCTUnwrap(compressDeflate(Data(plain.utf8)))
        let key: [UInt8] = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105]
        var body = Data([107, 114, 99, 49]) // "krc1" 4 字节头
        for i in 0..<compressed.count {
            body.append(compressed[i] ^ key[i % key.count])
        }
        let decrypted = SourceCrypto.krcDecrypt(base64Text: body.base64EncodedString())
        XCTAssertEqual(decrypted, plain)
    }

    func testQRCFixedVector() throws {
        let hex = "4C44FAEC4E31E0B2A7BB00311750F43BBB02CBF57063BB9AF4F9DBF264FA524A2FC65FFF530911B213746791390CAD982757BF951136069CCF95E35B68210A56"
        let expected = "[ti:Fixture Song]\n[00:01.00]Hello world\n[00:03.00]Second line\n\n"
        XCTAssertEqual(SourceCrypto.qrcDecrypt(hex: hex), expected)
        // 小写 / 首尾空白也应能解析。
        XCTAssertEqual(SourceCrypto.qrcDecrypt(hex: " \(hex.lowercased())\n"), expected)
    }

    func testQRCRejectsEmpty() {
        XCTAssertNil(SourceCrypto.qrcDecrypt(hex: ""))
        XCTAssertNil(SourceCrypto.qrcDecrypt(hex: "zz"))
    }

    // MARK: 压缩辅助（raw deflate，对齐上游 CompressionStream('deflate')）

    private func compressDeflate(_ data: Data) -> Data? {
        var dst = Data(count: data.count * 4 + 1024)
        let written = dst.withUnsafeMutableBytes { dstB -> Int in
            data.withUnsafeBytes { srcB in
                compression_encode_buffer(dstB.baseAddress, dst.count,
                                          srcB.baseAddress, data.count,
                                          nil, COMPRESSION_DEFLATE_RAW)
            }
        }
        guard written > 0 else { return nil }
        return dst.prefix(written)
    }
}
