import Foundation
import Compression

// 测试用 ZIP 构造器（stored / deflate 两种方法，CRC 置 0——解析器不校验 CRC）

enum ZipTestBuilder {
    static func le16(_ v: UInt16) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff)])
    }
    static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
              UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
    }

    static func deflate(_ data: Data) -> Data {
        var dst = Data(count: data.count * 2 + 64)
        let n = dst.withUnsafeMutableBytes { dstBuf in
            data.withUnsafeBytes { srcBuf in
                compression_encode_buffer(
                    dstBuf.baseAddress, dst.count,
                    srcBuf.baseAddress, data.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        return dst.prefix(n)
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
                payload = deflate(entry.data)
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
