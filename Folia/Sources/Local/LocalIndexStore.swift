import Foundation
import SQLite3

// MARK: - 本地曲库索引（系统 SQLite3；自建倒排 + 中文二元分词，无第三方库）
// 方案决议（见 docs/reports/sources-a.md）：
//  - 曲目持久化在 SQLite3 表 tracks；倒排索引表 tokens(token, track_id)。
//  - 分词：拉丁按词；CJK 按单字 + 相邻二元组；查询词同样分词后取交集（AND）。
//  - 10 万首规模：索引命中走 token 等值 + 交集，不做全表扫描。

final class LocalIndexStore: @unchecked Sendable {
    private let dbPath: URL
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(dbPath: URL) {
        self.dbPath = dbPath
    }

    deinit {
        sqlite3_close(db)
    }

    func open() throws {
        let dir = dbPath.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(dbPath.path, &handle) == SQLITE_OK else {
            throw SourceError(.invalidResponse, "本地索引数据库打开失败")
        }
        db = handle
        try exec("PRAGMA journal_mode=WAL;")
        try exec("""
            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                rel_path TEXT UNIQUE,
                folder TEXT,
                title TEXT,
                artists TEXT,
                album TEXT,
                payload BLOB,
                modified REAL
            );
            """)
        try exec("""
            CREATE TABLE IF NOT EXISTS tokens (
                token TEXT,
                track_id TEXT,
                field INTEGER
            );
            """)
        try exec("CREATE INDEX IF NOT EXISTS idx_tokens_token ON tokens(token);")
    }

    // MARK: 写入

    /// 全量重建：扫描结果落库并重建倒排索引。
    func replaceTracks(_ tracks: [LocalTrack]) throws {
        try exec("BEGIN TRANSACTION;")
        do {
            try exec("DELETE FROM tracks;")
            try exec("DELETE FROM tokens;")
            for track in tracks {
                try upsert(track, tokenReset: false)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// 增量应用扫描结果（新增/变更 upsert + 已移除 id），单事务；失败整体回滚并抛错，调用方据此保持内存与库一致。
    func applyScanChanges(upserts: [LocalTrack], deletions: [String]) throws {
        try exec("BEGIN TRANSACTION;")
        do {
            if let db {
                for id in deletions {
                    for sql in ["DELETE FROM tokens WHERE track_id = ?;", "DELETE FROM tracks WHERE id = ?;"] {
                        var stmt: OpaquePointer?
                        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                            throw SourceError(.invalidResponse, "索引删除语句准备失败")
                        }
                        sqlite3_bind_text(stmt, 1, id, -1, Self.transient)
                        let step = sqlite3_step(stmt)
                        sqlite3_finalize(stmt)
                        guard step == SQLITE_DONE else {
                            throw SourceError(.invalidResponse, "索引删除失败：\(id)")
                        }
                    }
                }
            }
            for track in upserts {
                try upsert(track)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    func upsert(_ track: LocalTrack, tokenReset: Bool = true) throws {
        guard let db else { return }
        let payload = try JSONEncoder().encode(track)
        let artists = track.artistNames.joined(separator: ",")
        var stmt: OpaquePointer?
        let sql = """
            INSERT OR REPLACE INTO tracks(id, rel_path, folder, title, artists, album, payload, modified)
            VALUES(?,?,?,?,?,?,?,?);
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SourceError(.invalidResponse, "索引语句准备失败")
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, track.id, -1, Self.transient)
        sqlite3_bind_text(stmt, 2, track.relativePath, -1, Self.transient)
        sqlite3_bind_text(stmt, 3, track.folder, -1, Self.transient)
        sqlite3_bind_text(stmt, 4, track.title, -1, Self.transient)
        sqlite3_bind_text(stmt, 5, artists, -1, Self.transient)
        sqlite3_bind_text(stmt, 6, track.albumName, -1, Self.transient)
        payload.withUnsafeBytes { sqlite3_bind_blob(stmt, 7, $0.baseAddress, Int32(payload.count), Self.transient) }
        sqlite3_bind_double(stmt, 8, track.modifiedAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SourceError(.invalidResponse, "索引写入失败：\(track.relativePath)")
        }
        if tokenReset {
            var delStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM tokens WHERE track_id = ?;", -1, &delStmt, nil) == SQLITE_OK else {
                throw SourceError(.invalidResponse, "索引删除语句准备失败")
            }
            defer { sqlite3_finalize(delStmt) }
            sqlite3_bind_text(delStmt, 1, track.id, -1, Self.transient)
            guard sqlite3_step(delStmt) == SQLITE_DONE else {
                throw SourceError(.invalidResponse, "索引删除失败：\(track.relativePath)")
            }
        }
        try insertTokens(for: track)
    }

    private func insertTokens(for track: LocalTrack) throws {
        let fields: [(String, Int)] = [
            (track.title, 0), (track.artistNames.joined(separator: " "), 1),
            (track.albumName, 2), (track.folder, 3),
        ]
        for (text, field) in fields {
            for token in Self.tokenize(text) {
                try insertToken(token, trackId: track.id, field: field)
            }
        }
    }

    private func insertToken(_ token: String, trackId: String, field: Int) throws {
        guard let db else { return }
        var stmt: OpaquePointer?
        let sql = "INSERT INTO tokens(token, track_id, field) VALUES(?,?,?);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SourceError(.invalidResponse, "索引写入语句准备失败")
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, token, -1, Self.transient)
        sqlite3_bind_text(stmt, 2, trackId, -1, Self.transient)
        sqlite3_bind_int(stmt, 3, Int32(field))
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SourceError(.invalidResponse, "索引写入失败：token=\(token)")
        }
    }

    // MARK: 读取

    func allTracks() -> [LocalTrack] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM tracks ORDER BY folder, title;", -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }
        var out: [LocalTrack] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let blob = sqlite3_column_blob(stmt, 0) else { continue }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            let data = Data(bytes: blob, count: count)
            if let track = try? JSONDecoder().decode(LocalTrack.self, from: data) { out.append(track) }
        }
        return out
    }

    /// 搜索：查询词分词后取交集；空关键字返回空。
    func search(keyword: String) -> [LocalTrack] {
        let tokens = Self.tokenize(keyword)
        guard !tokens.isEmpty, let db else { return [] }
        var candidates: Set<String>?
        for token in tokens {
            var stmt: OpaquePointer?
            let sql = "SELECT track_id FROM tokens WHERE token = ?;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, token, -1, Self.transient)
            var hit: Set<String> = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let id = sqlite3_column_text(stmt, 0) {
                    hit.insert(String(cString: id))
                }
            }
            if let existing = candidates {
                candidates = existing.intersection(hit)
            } else {
                candidates = hit
            }
            if candidates?.isEmpty == true { return [] }
        }
        guard let ids = candidates else { return [] }
        return tracks(where: Array(ids))
    }

    func songs(inFolder folder: String) -> [LocalTrack] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = "SELECT payload FROM tracks WHERE folder = ? ORDER BY title;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, folder, -1, Self.transient)
        return decodeRows(stmt)
    }

    func songs(inAlbum album: String) -> [LocalTrack] {
        tracks(matching: "album", value: album)
    }

    func songs(byArtist artist: String) -> [LocalTrack] {
        tracks(matching: "artists", value: artist)
    }

    func albums() -> [(name: String, count: Int, artist: String?)] {
        grouped(column: "album")
    }

    func artists() -> [(name: String, count: Int)] {
        grouped(column: "artists").map { ($0.name, $0.count) }
    }

    func folders() -> [(name: String, count: Int)] {
        grouped(column: "folder").map { ($0.name, $0.count) }
    }

    private func grouped(column: String) -> [(name: String, count: Int, artist: String?)] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = "SELECT \(column), COUNT(*) FROM tracks GROUP BY \(column) ORDER BY \(column);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [(name: String, count: Int, artist: String?)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let count = Int(sqlite3_column_int(stmt, 1))
            if !name.isEmpty { out.append((name, count, nil)) }
        }
        return out
    }

    private func tracks(matching column: String, value: String) -> [LocalTrack] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = "SELECT payload FROM tracks WHERE \(column) = ? ORDER BY title;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, value, -1, Self.transient)
        return decodeRows(stmt)
    }

    private func tracks(where ids: [String]) -> [LocalTrack] {
        guard let db, !ids.isEmpty else { return [] }
        let placeholders = ids.map { _ in "?" }.joined(separator: ",")
        var stmt: OpaquePointer?
        let sql = "SELECT payload FROM tracks WHERE id IN (\(placeholders));"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (index, id) in ids.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), id, -1, Self.transient)
        }
        return decodeRows(stmt)
    }

    private func decodeRows(_ stmt: OpaquePointer?) -> [LocalTrack] {
        guard let stmt else { return [] }
        var out: [LocalTrack] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let blob = sqlite3_column_blob(stmt, 0) else { continue }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            let data = Data(bytes: blob, count: count)
            if let track = try? JSONDecoder().decode(LocalTrack.self, from: data) { out.append(track) }
        }
        return out
    }

    // MARK: 分词

    static func tokenize(_ text: String) -> [String] {
        let normalized = text.folding(options: .diacriticInsensitive, locale: .current)
            .lowercased()
        var tokens: [String] = []
        var latinRun = ""
        var cjkRun: [String] = []

        func flushLatin() {
            if !latinRun.isEmpty {
                tokens.append(latinRun)
                latinRun = ""
            }
        }
        func flushCjk() {
            // 连续 CJK 片段内：逐字单字 + 相邻二元组都入索引（单字保召回，二元组保短语精度）。
            // 片段边界（空格/标点/拉丁）处 flush，二元组不跨段，避免「晴天 周杰伦」拼出跨词伪二元组。
            for ch in cjkRun { tokens.append(ch) }
            for i in 0..<max(0, cjkRun.count - 1) {
                tokens.append(cjkRun[i] + cjkRun[i + 1])
            }
            cjkRun.removeAll(keepingCapacity: true)
        }

        for scalar in normalized.unicodeScalars {
            if scalar.isASCII, CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                flushCjk()
                latinRun.append(Character(scalar))
            } else {
                flushLatin()
                if scalar.properties.isWhitespace || CharacterSet.punctuationCharacters.contains(scalar) {
                    flushCjk()
                } else {
                    cjkRun.append(String(scalar))
                }
            }
        }
        flushLatin()
        flushCjk()
        return Array(Set(tokens))
    }

    // MARK: 内部

    private func exec(_ sql: String) throws {
        guard let db else { return }
        var errorMsg: UnsafeMutablePointer<Int8>?
        guard sqlite3_exec(db, sql, nil, nil, &errorMsg) == SQLITE_OK else {
            let msg = errorMsg.map { String(cString: $0) } ?? "sqlite error"
            sqlite3_free(errorMsg)
            throw SourceError(.invalidResponse, "索引执行失败：\(msg)")
        }
    }
}
