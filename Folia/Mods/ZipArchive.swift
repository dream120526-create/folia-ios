import Foundation
import CZlib

// MARK: - 自写 ZIP 解析（无第三方库）
//
// 解析结构：End of Central Directory → 中央目录条目 → 本地文件头 → 数据。
// 压缩方法：0=stored（原样），8=deflate（raw deflate，RFC 1951，系统 libz windowBits=-15，与音源 SourceCrypto 同口径）。
// 安全：拒绝路径穿越（`..`、绝对路径、盘符、反斜杠），条目名归一化后落盘。

public enum ZipArchiveError: LocalizedError {
    case notZip
    case truncated
    case badCentralDirectory
    case unsupportedCompression(UInt16)
    case decompressFailed
    case pathTraversal(String)

    public var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的 ZIP 归档"
        case .truncated: return "ZIP 归档被截断"
        case .badCentralDirectory: return "ZIP 中央目录解析失败"
        case .unsupportedCompression(let m): return "不支持的压缩方法：\(m)"
        case .decompressFailed: return "条目解压失败"
        case .pathTraversal(let p): return "条目路径非法（疑似穿越）：\(p)"
        }
    }
}

/// 解压后的单个条目
public struct ZipEntry: Sendable {
    public let name: String
    public let data: Data
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
}

enum ZipArchive {
    private static let eocdSignature: UInt32 = 0x06054B50
    private static let centralSignature: UInt32 = 0x02014B50
    private static let localSignature: UInt32 = 0x04034B50

    static func parse(data: Data) throws -> [ZipEntry] {
        guard data.count >= 22 else { throw ZipArchiveError.truncated }
        // 定位 EOCD（最多扫描末尾 64KB 注释区）
        let scanStart = max(0, data.count - 65557)
        var eocdOffset: Int?
        for offset in stride(from: data.count - 22, through: scanStart, by: -1) {
            let sig = readU32(data, offset: offset)
            if sig == eocdSignature { eocdOffset = offset; break }
        }
        guard let eocd = eocdOffset else { throw ZipArchiveError.notZip }

        let cdCount = readU16(data, offset: eocd + 10)
        let cdOffset = Int(readU32(data, offset: eocd + 16))
        guard cdOffset >= 0, cdOffset < data.count else { throw ZipArchiveError.badCentralDirectory }

        var entries: [ZipEntry] = []
        var cursor = cdOffset
        for _ in 0..<cdCount {
            guard readU32(data, offset: cursor) == centralSignature else {
                throw ZipArchiveError.badCentralDirectory
            }
            let method = readU16(data, offset: cursor + 10)
            let crc = readU32(data, offset: cursor + 16)
            let compressedSize = readU32(data, offset: cursor + 20)
            let uncompressedSize = readU32(data, offset: cursor + 24)
            let nameLength = Int(readU16(data, offset: cursor + 28))
            let extraLength = Int(readU16(data, offset: cursor + 30))
            let commentLength = Int(readU16(data, offset: cursor + 32))
            let localOffset = Int(readU32(data, offset: cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLength <= data.count else { throw ZipArchiveError.truncated }
            let rawName = String(data: data.subdata(in: nameStart..<(nameStart + nameLength)),
                                 encoding: .utf8) ?? ""
            let safeName = try safePath(rawName)

            // 本地文件头定位数据起点
            guard readU32(data, offset: localOffset) == localSignature else {
                throw ZipArchiveError.badCentralDirectory
            }
            let localNameLength = Int(readU16(data, offset: localOffset + 26))
            let localExtraLength = Int(readU16(data, offset: localOffset + 28))
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            let compSize = Int(compressedSize)
            guard dataStart + compSize <= data.count else { throw ZipArchiveError.truncated }
            let payload = data.subdata(in: dataStart..<(dataStart + compSize))

            let uncompressed: Data
            switch method {
            case 0:
                uncompressed = payload
            case 8:
                uncompressed = try inflateStream(raw: payload, expected: Int(uncompressedSize))
            default:
                throw ZipArchiveError.unsupportedCompression(method)
            }

            entries.append(ZipEntry(
                name: safeName,
                data: uncompressed,
                compressedSize: UInt64(compSize),
                uncompressedSize: UInt64(uncompressedSize)))

            cursor = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    // MARK: - 路径安全

    static func safePath(_ raw: String) throws -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.hasPrefix("/"),
              !(normalized.first?.isLetter == true && normalized.contains(":")),
              !normalized.contains("..") else {
            throw ZipArchiveError.pathTraversal(raw)
        }
        let parts = normalized.split(separator: "/").map(String.init).filter { $0 != "." && !$0.isEmpty }
        guard !parts.isEmpty else { throw ZipArchiveError.pathTraversal(raw) }
        return parts.joined(separator: "/")
    }

    // MARK: - 解压（裸 deflate → 系统 libz，windowBits=-15，与音源 SourceCrypto 同口径）

    // 本地方法改名 inflateStream，避让 libz C 函数 inflate（模式 P：本地符号遮蔽 C 函数）。
    private static func inflateStream(raw: Data, expected: Int) throws -> Data {
        var stream = z_stream()
        stream.zalloc = nil
        stream.zfree = nil
        stream.opaque = nil
        let initErr = withUnsafeMutablePointer(to: &stream) {
            inflateInit2_($0, -15, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        }
        guard initErr == Z_OK else { throw ZipArchiveError.decompressFailed }
        defer { _ = withUnsafeMutablePointer(to: &stream) { inflateEnd($0) } }

        let srcBytes = [UInt8](raw)
        let output: Data? = srcBytes.withUnsafeBytes { srcRaw -> Data? in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: Bytef.self) else { return nil }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcBase)
            stream.avail_in = uInt(srcBytes.count)

            var out = Data()
            var chunk = [UInt8](repeating: 0, count: 65_536)
            while true {
                guard let outBase = chunk.withUnsafeMutableBytes({ $0.baseAddress }) else { return nil }
                stream.next_out = outBase.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(chunk.count)
                let status = withUnsafeMutablePointer(to: &stream) { inflate($0, Z_NO_FLUSH) }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 { out.append(contentsOf: chunk[0..<produced]) }
                if status == Z_STREAM_END { break }
                if status != Z_OK { return nil }
                if stream.avail_out == uInt(chunk.count) { return nil } // 无进展，避免死循环
            }
            return out
        }
        guard let output else { throw ZipArchiveError.decompressFailed }
        if expected > 0, output.count != expected { throw ZipArchiveError.decompressFailed }
        return output
    }

    // MARK: - 二进制小工具（小端）

    private static func readU16(_ data: Data, offset: Int) -> UInt16 {
        data.subdata(in: offset..<(offset + 2)).withUnsafeBytes { $0.load(as: UInt16.self) }.littleEndian
    }
    private static func readU32(_ data: Data, offset: Int) -> UInt32 {
        data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.load(as: UInt32.self) }.littleEndian
    }
}
