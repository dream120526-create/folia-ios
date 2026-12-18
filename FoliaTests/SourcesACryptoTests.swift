import XCTest
import CZlib
@testable import Folia

// MARK: - 加密 / 解密单测：MD5/SHA256、KRC、QRC、libz 解压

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
        let compressed = try XCTUnwrap(compressRawDeflate(Data(plain.utf8)))
        let key: [UInt8] = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105]
        var body = Data([107, 114, 99, 49]) // "krc1" 4 字节头
        for i in 0..<compressed.count {
            body.append(compressed[i] ^ key[i % key.count])
        }
        let decrypted = SourceCrypto.krcDecrypt(base64Text: body.base64EncodedString())
        XCTAssertEqual(decrypted, plain)
    }

    func testDecompressZlibGoldenVector() {
        // zlib（带 2 字节头 + adler32 尾）已知向量。
        let zlibHex = "789cf348cdc9c957a8cac94c0200145503c6"
        let data: Data = Data(hexString: zlibHex)
        XCTAssertEqual(data.count, 18)
        XCTAssertEqual(SourceCrypto.decompressZlib(data), Data("Hello zlib".utf8))
    }

    func testDecompressRawDeflateGoldenVector() {
        // 裸 deflate（windowBits=-15，无 zlib 头）已知向量，回退路径。
        let deflateHex = "f348cdc9c957284a2c5748494dcb492c490500"
        let data: Data = Data(hexString: deflateHex)
        XCTAssertEqual(SourceCrypto.decompressZlib(data), Data("Hello raw deflate".utf8))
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

    // MARK: 压缩辅助（libz 裸 deflate，windowBits=-15）

    private func compressRawDeflate(_ data: Data) -> Data? {
        var stream = z_stream()
        let initErr = withUnsafeMutablePointer(to: &stream) { sp in
            deflateInit2_(sp, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY,
                          zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        }
        guard initErr == Z_OK else { return nil }
        defer {
            _ = withUnsafeMutablePointer(to: &stream) { deflateEnd($0) }
        }

        let srcBytes = [UInt8](data)
        return srcBytes.withUnsafeBytes { srcRaw -> Data? in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: Bytef.self) else { return nil }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcBase)
            stream.avail_in = uInt(srcBytes.count)

            var out = Data()
            var chunk = [UInt8](repeating: 0, count: 65_536)
            while true {
                guard let outBase = chunk.withUnsafeMutableBytes({ $0.baseAddress }) else { return nil }
                stream.next_out = outBase.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(chunk.count)
                let status = withUnsafeMutablePointer(to: &stream) { deflate($0, Z_FINISH) }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 { out.append(contentsOf: chunk[0..<produced]) }
                if status == Z_STREAM_END { return out }
                if status != Z_OK { return nil }
            }
        }
    }
}

private extension Data {
    init(hexString: String) {
        let cleaned = hexString.dropFirst(0)
        var bytes: [UInt8] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            let pair = cleaned[index..<next]
            bytes.append(UInt8(pair, radix: 16) ?? 0)
            index = next
        }
        self.init(bytes)
    }
}
