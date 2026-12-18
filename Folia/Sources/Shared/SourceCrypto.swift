import Foundation
import CommonCrypto
import CZlib

// JS `>>>` 为 32 位无符号右移；运算符声明见 Operators.swift，实现留在本文件。
private func >>> (lhs: UInt32, rhs: Int) -> UInt32 { lhs >> UInt32(truncatingIfNeeded: rhs) }
private func >>>= (lhs: inout UInt32, rhs: Int) { lhs = lhs >> UInt32(truncatingIfNeeded: rhs) }

// MARK: - 共享加密 / 解码工具（仅系统框架：CommonCrypto / libz）
// 对齐上游 packages/folium-source-kit/src/krcDecrypt.ts、qrcDecrypt.ts。
// KRC：base64 → 跳 4 字节头 → XOR 静态密钥 → zlib 解压。
// QRC：十六进制密文 → 手写 DES/3DES 解密（标准 DES S-box/置换，逐位移植，不猜签名）→ zlib 解压。

enum SourceCrypto {

    // MARK: 哈希

    /// MD5 十六进制（CommonCrypto CC_MD5）。
    static func md5Hex(_ text: String) -> String {
        md5Hex(Data(text.utf8))
    }

    static func md5Hex(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { src in
            _ = CC_MD5(src.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ text: String) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        Data(text.utf8).withUnsafeBytes { src in
            _ = CC_SHA256(src.baseAddress, CC_LONG(text.utf8.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: KRC（酷狗）

    private static let krcKey: [UInt8] = [
        64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105,
    ]

    /// 解码 KRC 明文歌词。`base64Text` 为酷狗 `/lyric` 回包的 base64 content。失败返回 nil。
    static func krcDecrypt(base64Text: String) -> String? {
        guard let raw = Data(base64Encoded: base64Text, options: .ignoreUnknownCharacters),
              raw.count > 4 else { return nil }
        let body = raw.subdata(in: 4..<raw.count)
        var xored = [UInt8](repeating: 0, count: body.count)
        for i in 0..<body.count {
            xored[i] = body[i] ^ krcKey[i % krcKey.count]
        }
        guard let inflated = decompressZlib(Data(xored)) else { return nil }
        return String(data: inflated, encoding: .utf8)
    }

    // MARK: QRC（QQ）

    /// QRC 密钥（24 字节 ASCII），对齐上游 qrcDecrypt.ts 的 `!@#)(*$%123ZXC!@!@#)(NHL`。
    private static let qrcKey = Array("!@#)(*$%123ZXC!@!@#)(NHL".utf8)

    /// 解码 QRC 明文歌词。`hex` 为 QQ 回包的十六进制密文。失败返回 nil。
    static func qrcDecrypt(hex: String) -> String? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bytes = Self.hexToBytes(cleaned), !bytes.isEmpty else { return nil }
        let schedule = tripleDesKeySchedule(key: qrcKey, mode: 0) // 0 = DECRYPT
        var out = Data()
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 8, bytes.count)
            var block = Array(bytes[offset..<end])
            if block.count < 8 { block.append(contentsOf: [UInt8](repeating: 0, count: 8 - block.count)) }
            let decrypted = tripleDesCrypt(block, schedule: schedule)
            out.append(contentsOf: decrypted[0..<(end - offset)])
            offset = end
        }
        guard let inflated = decompressZlib(out) else { return nil }
        return String(data: inflated, encoding: .utf8)
    }

    // MARK: 解压（系统 libz；先 zlib 流，回退裸 deflate）

    static func decompressZlib(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        if let out = inflateStream(data, windowBits: 15) { return out }
        return inflateStream(data, windowBits: -15)
    }

    // 命名避开导入的 libz `inflate` C 符号，避免本地方法遮蔽解压函数。
    private static func inflateStream(_ data: Data, windowBits: Int32) -> Data? {
        var stream = z_stream()
        stream.zalloc = nil
        stream.zfree = nil
        stream.opaque = nil
        let initErr = withUnsafeMutablePointer(to: &stream) { sp in
            inflateInit2_(sp, windowBits, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        }
        guard initErr == Z_OK else { return nil }
        defer {
            _ = withUnsafeMutablePointer(to: &stream) { inflateEnd($0) }
        }

        let srcBytes = [UInt8](data)
        return srcBytes.withUnsafeBytes { srcRaw -> Data? in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: Bytef.self) else { return nil }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcBase)
            stream.avail_in = uInt(srcBytes.count)

            var output = Data()
            var chunk = [UInt8](repeating: 0, count: 65_536)
            while true {
                guard let outBase = chunk.withUnsafeMutableBytes({ $0.baseAddress }) else { return nil }
                stream.next_out = outBase.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(chunk.count)
                let status = withUnsafeMutablePointer(to: &stream) { inflate($0, Z_NO_FLUSH) }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 { output.append(contentsOf: chunk[0..<produced]) }
                if status == Z_STREAM_END { return output }
                if status != Z_OK { return nil }
                if stream.avail_out == uInt(chunk.count) { return nil } // 无进展，避免死循环
            }
        }
    }

    // MARK: 字节 / 编码辅助

    static func hexToBytes(_ hex: String) -> [UInt8]? {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let high = hexNibble(chars[i]), let low = hexNibble(chars[i + 1]) else { return nil }
            bytes.append((high << 4) | low)
        }
        return bytes
    }

    private static func hexNibble(_ ch: Character) -> UInt8? {
        switch ch {
        case "0"..."9": return UInt8(ch.asciiValue! - 48)
        case "a"..."f": return UInt8(ch.asciiValue! - 97 + 10)
        case "A"..."F": return UInt8(ch.asciiValue! - 65 + 10)
        default: return nil
        }
    }

    /// 随机大写字母数字串（酷狗 dfid / mid 占位用）。
    static func randomString(_ length: Int) -> String {
        let pool = "1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        return String((0..<length).map { _ in pool.randomElement()! })
    }
}

// MARK: - DES / 3DES（逐位移植上游 qrcDecrypt.ts；标准 DES S-box 与置换）

/// DES S-box（8 组 × 4 行 × 16 列），对齐上游 SBOX。
private let desSBOX: [[[Int]]] = [
    [
        [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7],
        [0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8],
        [4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0],
        [15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
    ],
    [
        [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10],
        [3, 13, 4, 7, 15, 2, 8, 15, 12, 0, 1, 10, 6, 9, 11, 5],
        [0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15],
        [13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
    ],
    [
        [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8],
        [13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1],
        [13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7],
        [1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
    ],
    [
        [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15],
        [13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9],
        [10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4],
        [3, 15, 0, 6, 10, 10, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
    ],
    [
        [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9],
        [14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6],
        [4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14],
        [11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
    ],
    [
        [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11],
        [10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8],
        [9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6],
        [4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
    ],
    [
        [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1],
        [13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6],
        [1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2],
        [6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
    ],
    [
        [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7],
        [1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2],
        [7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8],
        [2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
    ],
]

private func desBitnum(_ a: [UInt8], _ b: Int, _ c: Int) -> UInt32 {
    let index = (b / 32) * 4 + 3 - (b % 32) / 8
    let shift = 7 - (b % 8)
    return UInt32((Int(a[index]) >> shift) & 1) << c
}

private func desBitnumIntr(_ a: UInt32, _ b: Int, _ c: Int) -> UInt32 {
    ((a >> (31 - b)) & 1) << c
}

private func desBitnumIntl(_ a: UInt32, _ b: Int, _ c: Int) -> UInt32 {
    ((a << b) & 0x80000000) >> c
}

private func desSboxBit(_ a: Int) -> Int {
    (a & 32) | ((a & 31) >> 1) | ((a & 1) << 4)
}

/// S-box 扁平视图（8×64，行主序拼接），对齐上游 SBOX[i][0..63] 的索引方式。
private let desSBOXFlat: [[Int]] = desSBOX.map { $0.flatMap { $0 } }

private func desInitialPermutation(_ input: [UInt8]) -> (UInt32, UInt32) {
    var s0: UInt32 = 0
    var s1: UInt32 = 0
    let p0 = [57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
              61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7]
    let p1 = [56, 48, 40, 32, 24, 16, 8, 0, 58, 50, 42, 34, 26, 18, 10, 2,
              60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22, 14, 6]
    for i in 0..<32 { s0 |= desBitnum(input, p0[i], 31 - i) }
    for i in 0..<32 { s1 |= desBitnum(input, p1[i], 31 - i) }
    return (s0 >>> 0, s1 >>> 0)
}

private func desInversePermutation(_ s0: UInt32, _ s1: UInt32) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: 8)
    // 每字节：intr(s1,b,7) | intr(s0,b,6) | intr(s1,b+8,5) | intr(s0,b+8,4) |
    //         intr(s1,b+16,3) | intr(s0,b+16,2) | intr(s1,b+24,1) | intr(s0,b+24,0)
    let rows: [(dest: Int, b: Int)] = [
        (3, 7), (2, 6), (1, 5), (0, 4), (7, 3), (6, 2), (5, 1), (4, 0),
    ]
    for (dest, b) in rows {
        data[dest] = UInt8(
            desBitnumIntr(s1, b, 7) | desBitnumIntr(s0, b, 6) |
            desBitnumIntr(s1, b + 8, 5) | desBitnumIntr(s0, b + 8, 4) |
            desBitnumIntr(s1, b + 16, 3) | desBitnumIntr(s0, b + 16, 2) |
            desBitnumIntr(s1, b + 24, 1) | desBitnumIntr(s0, b + 24, 0)
        )
    }
    return data
}

private func desRoundFunction(_ state: UInt32, _ key: [Int]) -> UInt32 {
    let t1a: UInt32 = desBitnumIntl(state, 31, 0) | ((state & 0xf000_0000) >> 1)
    let t1b: UInt32 = desBitnumIntl(state, 4, 5) | desBitnumIntl(state, 3, 6)
    let t1c: UInt32 = ((state & 0x0f00_0000) >> 3) | desBitnumIntl(state, 8, 11)
    let t1d: UInt32 = desBitnumIntl(state, 7, 12) | ((state & 0x00f0_0000) >> 5)
    let t1e: UInt32 = desBitnumIntl(state, 12, 17) | desBitnumIntl(state, 11, 18)
    let t1f: UInt32 = ((state & 0x000f_0000) >> 7) | desBitnumIntl(state, 16, 23)
    let t1: UInt32 = t1a | t1b | t1c | t1d | t1e | t1f

    let t2a: UInt32 = desBitnumIntl(state, 15, 0) | ((state & 0x0000_f000) << 15)
    let t2b: UInt32 = desBitnumIntl(state, 20, 5) | desBitnumIntl(state, 19, 6)
    let t2c: UInt32 = ((state & 0x0000_0f00) << 13) | desBitnumIntl(state, 24, 11)
    let t2d: UInt32 = desBitnumIntl(state, 23, 12) | ((state & 0x0000_00f0) << 11)
    let t2e: UInt32 = desBitnumIntl(state, 28, 17) | desBitnumIntl(state, 27, 18)
    let t2f: UInt32 = ((state & 0x0000_000f) << 9) | desBitnumIntl(state, 0, 23)
    let t2: UInt32 = t2a | t2b | t2c | t2d | t2e | t2f

    let lrg = [
        Int((t1 >> 24) & 0xff), Int((t1 >> 16) & 0xff), Int((t1 >> 8) & 0xff),
        Int((t2 >> 24) & 0xff), Int((t2 >> 16) & 0xff), Int((t2 >> 8) & 0xff),
    ]
    let xor = zip(lrg, key).map { $0 ^ $1 }

    let o0: UInt32 = UInt32(desSBOXFlat[0][desSboxBit(xor[0] >> 2)]) << 28
    let o1: UInt32 = UInt32(desSBOXFlat[1][desSboxBit(((xor[0] & 0x03) << 4) | (xor[1] >> 4))]) << 24
    let o2: UInt32 = UInt32(desSBOXFlat[2][desSboxBit(((xor[1] & 0x0f) << 2) | (xor[2] >> 6))]) << 20
    let o3: UInt32 = UInt32(desSBOXFlat[3][desSboxBit(xor[2] & 0x3f)]) << 16
    let o4: UInt32 = UInt32(desSBOXFlat[4][desSboxBit(xor[3] >> 2)]) << 12
    let o5: UInt32 = UInt32(desSBOXFlat[5][desSboxBit(((xor[3] & 0x03) << 4) | (xor[4] >> 4))]) << 8
    let o6: UInt32 = UInt32(desSBOXFlat[6][desSboxBit(((xor[4] & 0x0f) << 2) | (xor[5] >> 6))]) << 4
    let o7: UInt32 = UInt32(desSBOXFlat[7][desSboxBit(xor[5] & 0x3f)])
    let outputState: UInt32 = o0 | o1 | o2 | o3 | o4 | o5 | o6 | o7

    let inv: [Int] = [15, 6, 19, 20, 28, 11, 27, 16, 0, 14, 22, 25, 4, 17, 30, 9,
                      1, 7, 23, 13, 31, 26, 2, 8, 18, 12, 29, 5, 21, 10, 3, 24]
    var out: UInt32 = 0
    for i in 0..<32 { out |= desBitnumIntl(outputState, inv[i], Int(i)) }
    return out
}

private func desCrypt(_ input: [UInt8], _ keySchedule: [[Int]]) -> [UInt8] {
    var (s0, s1) = desInitialPermutation(input)
    for idx in 0..<15 {
        let previousS1 = s1
        s1 = (desRoundFunction(s1, keySchedule[idx]) ^ s0) >>> 0
        s0 = previousS1
    }
    s0 = (desRoundFunction(s1, keySchedule[15]) ^ s0) >>> 0
    return desInversePermutation(s0, s1)
}

private func desKeySchedule(key: [UInt8], mode: Int) -> [[Int]] {
    let roundShift = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1]
    let permC = [56, 48, 40, 32, 24, 16, 8, 0, 57, 49, 41, 33, 25, 17, 9, 1,
                 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 27, 19, 11, 3]
    let permD = [62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5,
                 60, 52, 44, 36, 28, 20, 12, 4, 27, 19, 11, 3]
    let compression = [
        13, 16, 10, 23, 0, 4, 2, 27, 14, 5, 20, 9, 22, 18, 11, 3, 25, 7, 15, 6, 26, 19, 12, 1,
        40, 51, 30, 36, 46, 54, 29, 39, 50, 44, 32, 47, 43, 48, 38, 55, 33, 52, 45, 41, 49, 35, 28, 31,
    ]

    var c: UInt32 = 0
    var d: UInt32 = 0
    for i in 0..<28 { c |= desBitnum(key, permC[i], 31 - i) }
    for i in 0..<28 { d |= desBitnum(key, permD[i], 31 - i) }
    c >>>= 0; d >>>= 0

    var schedule: [[Int]] = Array(repeating: Array(repeating: 0, count: 6), count: 16)
    for i in 0..<16 {
        c = (((c << roundShift[i]) | (c >> (28 - roundShift[i]))) & 0xfffffff0) >>> 0
        d = (((d << roundShift[i]) | (d >> (28 - roundShift[i]))) & 0xfffffff0) >>> 0
        let togen = mode == 0 ? 15 - i : i
        for j in 0..<24 {
            schedule[togen][j / 8] |= Int(desBitnumIntr(c, compression[j], 7 - (j % 8)))
        }
        for j in 24..<48 {
            schedule[togen][j / 8] |= Int(desBitnumIntr(d, compression[j] - 27, 7 - (j % 8)))
        }
    }
    return schedule
}

private func tripleDesKeySchedule(key: [UInt8], mode: Int) -> [[[Int]]] {
    let key0 = Array(key[0..<8])
    let key8 = Array(key[8..<16])
    let key16 = Array(key[16..<24])
    if mode == 1 { // ENCRYPT
        return [desKeySchedule(key: key0, mode: 1), desKeySchedule(key: key8, mode: 0), desKeySchedule(key: key16, mode: 1)]
    }
    return [desKeySchedule(key: key16, mode: 0), desKeySchedule(key: key8, mode: 1), desKeySchedule(key: key0, mode: 0)]
}

private func tripleDesCrypt(_ data: [UInt8], schedule: [[[Int]]]) -> [UInt8] {
    var temp = data
    for i in 0..<3 { temp = desCrypt(temp, schedule[i]) }
    return temp
}
