import Foundation
import CZlib

// 测试用 ZIP 构造器（stored / deflate 两种方法，CRC 置 0——解析器不校验 CRC）

enum ZipTestBuilder {
    static func le16(_ v: UInt16) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff)])
    }
    static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
              UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
    }

    // 裸 deflate（windowBits=-15），与 ZipArchive 解析器 inflate 同口径往返。
    // 本地方法改名 deflateStream，避让 libz C 函数 deflate（模式 P：本地符号遮蔽 C 函数）。
    static func deflateStream(_ data: Data) -> Data {
        var stream = z_stream()
        stream.zalloc = nil
        stream.zfree = nil
        stream.opaque = nil
        let initErr = withUnsafeMutablePointer(to: &stream) {
            deflateInit2_($0, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY,
                          zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        }
        guard initErr == Z_OK else { return Data() }
        defer { _ = withUnsafeMutablePointer(to: &stream) { deflateEnd($0) } }

        let src = [UInt8](data)
        var dst = [UInt8](repeating: 0, count: data.count * 2 + 64)
        var out = Data()
        src.withUnsafeBytes { srcRaw in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: Bytef.self) else { return }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcBase)
            stream.avail_in = uInt(src.count)
            repeat {
                guard let outBase = dst.withUnsafeMutableBytes({ $0.baseAddress }) else { return }
                stream.next_out = outBase.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(dst.count)
                let status = withUnsafeMutablePointer(to: &stream) { deflate($0, Z_FINISH) }
                let produced = dst.count - Int(stream.avail_out)
                if produced > 0 { out.append(contentsOf: dst[0..<produced]) }
                if status == Z_STREAM_END || status != Z_OK { break }
            } while true
        }
        return out
    }

    static func makeZip(entries: [(name: String, data: Data, method: UInt16)]) -> Data {
        var locals = Data()
        var centrals = Data()
        var cursor: UInt32 = 0

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let payload: Data
            let compSize: UInt32
            if entry.method == 8 {
                payload = deflateStream(entry.data)
                compSize = UInt32(payload.count)
            } else {
                payload = entry.data
                compSize = UInt32(payload.count)
            }
            let localOffset = UInt32(locals.count)

            // 本地文件头
            var local = Data()
            local.append(le32(0x04034B50))
            local.append(le16(20)); local.append(le16(0))
            local.append(le16(entry.method))
            local.append(le16(0)); local.append(le16(0))
            local.append(le32(0))                  // crc
            local.append(le32(compSize))
            local.append(le32(UInt32(entry.data.count)))
            local.append(le16(UInt16(nameData.count)))
            local.append(le16(0))                  // extra
            local.append(nameData)
            local.append(payload)
            locals.append(local)

            // 中央目录条目
            var central = Data()
            central.append(le32(0x02014B50))
            central.append(le16(20)); central.append(le16(20))
            central.append(le16(0))
            central.append(le16(entry.method))
            central.append(le16(0)); central.append(le16(0))
            central.append(le32(0))
            central.append(le32(compSize))
            central.append(le32(UInt32(entry.data.count)))
            central.append(le16(UInt16(nameData.count)))
            central.append(le16(0)); central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0)); central.append(le32(0))
            central.append(le32(localOffset))
            central.append(nameData)
            centrals.append(central)

            _ = cursor
        }

        let cdOffset = UInt32(locals.count)
        var eocd = Data()
        eocd.append(le32(0x06054B50))
        eocd.append(le16(0)); eocd.append(le16(0))
        eocd.append(le16(UInt16(entries.count)))
        eocd.append(le16(UInt16(entries.count)))
        eocd.append(le32(UInt32(centrals.count)))
        eocd.append(le32(cdOffset))
        eocd.append(le16(0))

        return locals + centrals + eocd
    }
}
