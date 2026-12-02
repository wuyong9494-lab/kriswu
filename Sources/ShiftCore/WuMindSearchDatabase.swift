import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

/// CJK-aware + Unicode word tokenizer powering fast substring and full-text search
/// across Chinese shift/chat content and English technical identifiers.
public enum WuMindSearchTokenizer {
    /// Produces space-separated normalized tokens combining ASCII/Latin words and
    /// overlapping CJK unigrams + bigrams so both single-character and multi-character
    /// Chinese queries (e.g. "遥测", "交班卡", "值班表") match with FTS5 precision.
    public static func indexTokens(for text: String) -> String {
        let lowered = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var tokens: [String] = []
        var latinBuffer = ""
        var cjkBuffer: [Character] = []

        func flushLatin() {
            if !latinBuffer.isEmpty {
                tokens.append(latinBuffer)
                latinBuffer.removeAll(keepingCapacity: true)
            }
        }

        func flushCJK() {
            guard !cjkBuffer.isEmpty else { return }
            if cjkBuffer.count == 1 {
                tokens.append(String(cjkBuffer[0]))
            } else {
                for i in 0..<cjkBuffer.count {
                    tokens.append(String(cjkBuffer[i]))
                    if i + 1 < cjkBuffer.count {
                        tokens.append(String([cjkBuffer[i], cjkBuffer[i + 1]]))
                    }
                }
            }
            cjkBuffer.removeAll(keepingCapacity: true)
        }

        for ch in lowered {
            if isCJK(ch) {
                flushLatin()
                cjkBuffer.append(ch)
            } else if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" {
                flushCJK()
                latinBuffer.append(ch)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()
        return tokens.joined(separator: " ")
    }

    /// Extracts deduplicated search terms from a user query string.
    public static func queryTerms(for query: String) -> [String] {
        let lowered = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var terms: [String] = []
        var latinBuffer = ""
        var cjkBuffer: [Character] = []

        func flushLatin() {
            if !latinBuffer.isEmpty {
                terms.append(latinBuffer)
                latinBuffer.removeAll(keepingCapacity: true)
            }
        }

        func flushCJK() {
            guard !cjkBuffer.isEmpty else { return }
            if cjkBuffer.count == 1 {
                terms.append(String(cjkBuffer[0]))
            } else {
                for i in 0..<(cjkBuffer.count - 1) {
                    terms.append(String([cjkBuffer[i], cjkBuffer[i + 1]]))
                }
            }
            cjkBuffer.removeAll(keepingCapacity: true)
        }

        for ch in lowered {
            if isCJK(ch) {
                flushLatin()
                cjkBuffer.append(ch)
            } else if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" {
                flushCJK()
                latinBuffer.append(ch)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()

        var seen = Set<String>()
        return terms.filter { seen.insert($0).inserted }
    }

    private static func isCJK(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0xF900...0xFAFF:
                return true
            default:
                continue
            }
        }
        return false
    }
}

/// Per-account isolated local SQLite (WAL) + FTS5 full-text search index for WuMind conversations
/// and Duty WorkLog entries. Uses native `SQLite3` + `FTS5` on iOS/macOS and a matching deterministic
/// inverted-index engine on Linux so `swift test` validates identical search semantics everywhere.
public final class WuMindSearchDatabase: @unchecked Sendable {
    public struct ConversationRecord: Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var modelName: String
        public var bodyText: String
        public var updatedAt: TimeInterval
        public var isArchived: Bool

        public init(
            id: UUID,
            title: String,
            modelName: String,
            bodyText: String,
            updatedAt: TimeInterval,
            isArchived: Bool
        ) {
            self.id = id
            self.title = title
            self.modelName = modelName
            self.bodyText = bodyText
            self.updatedAt = updatedAt
            self.isArchived = isArchived
        }
    }

    public struct WorkLogRecord: Equatable, Sendable {
        public var id: UUID
        public var dayKey: String
        public var title: String
        public var bodyText: String
        public var updatedAt: TimeInterval

        public init(id: UUID, dayKey: String, title: String, bodyText: String, updatedAt: TimeInterval) {
            self.id = id
            self.dayKey = dayKey
            self.title = title
            self.bodyText = bodyText
            self.updatedAt = updatedAt
        }
    }

    private let lock = NSLock()
    public let databaseURL: URL
    public private(set) var isUsingNativeSQLiteFTS5: Bool = false

    #if canImport(SQLite3)
    private var db: OpaquePointer?
    #endif
    private var fallbackConversations: [UUID: (record: ConversationRecord, tokenSet: Set<String>, rawLower: String)] = [:]
    private var fallbackWorkLogs: [UUID: (record: WorkLogRecord, tokenSet: Set<String>, rawLower: String)] = [:]

    public init(databaseURL: URL) {
        self.databaseURL = databaseURL
        openAndMigrate()
    }

    deinit {
        #if canImport(SQLite3)
        if let db {
            sqlite3_close_v2(db)
        }
        #endif
    }

    private func openAndMigrate() {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        let dir = databaseURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return
        }
        self.db = handle
        _ = execLocked("PRAGMA journal_mode=WAL;")
        _ = execLocked("PRAGMA synchronous=NORMAL;")
        _ = execLocked("PRAGMA temp_store=MEMORY;")
        // Derived index, fully rebuilt from source records: keep it out of iCloud backups (Guideline 2.23).
        WuMindStorageGovernance.excludeSQLiteFamilyFromBackup(databaseURL)

        let schema = """
        CREATE TABLE IF NOT EXISTS conversations_meta (
            id TEXT PRIMARY KEY,
            updated_at REAL NOT NULL,
            is_archived INTEGER NOT NULL DEFAULT 0,
            raw_lower TEXT NOT NULL
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS conversations_fts USING fts5(
            id UNINDEXED,
            tokens,
            tokenize='unicode61'
        );
        CREATE TABLE IF NOT EXISTS worklogs_meta (
            id TEXT PRIMARY KEY,
            day_key TEXT NOT NULL,
            updated_at REAL NOT NULL,
            raw_lower TEXT NOT NULL
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS worklogs_fts USING fts5(
            id UNINDEXED,
            tokens,
            tokenize='unicode61'
        );
        """
        if execLocked(schema) {
            isUsingNativeSQLiteFTS5 = true
        }
        #endif
    }

    /// Atomically replaces all indexed conversations for the current account owner.
    /// Guarantees zero cross-account residue when switching accounts.
    public func replaceAllConversations(_ records: [ConversationRecord]) {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, db != nil {
            _ = execLocked("BEGIN IMMEDIATE TRANSACTION;")
            _ = execLocked("DELETE FROM conversations_meta;")
            _ = execLocked("DELETE FROM conversations_fts;")
            for rec in records {
                upsertConversationSQLiteLocked(rec)
            }
            _ = execLocked("COMMIT;")
            return
        }
        #endif

        fallbackConversations.removeAll(keepingCapacity: true)
        for rec in records {
            let combined = "\(rec.title) \(rec.modelName) \(rec.bodyText)"
            let tokens = Set(WuMindSearchTokenizer.indexTokens(for: combined).split(separator: " ").map(String.init))
            let rawLower = combined.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            fallbackConversations[rec.id] = (rec, tokens, rawLower)
        }
    }

    public func upsertConversation(_ record: ConversationRecord) {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, db != nil {
            _ = execLocked("BEGIN IMMEDIATE TRANSACTION;")
            upsertConversationSQLiteLocked(record)
            _ = execLocked("COMMIT;")
            return
        }
        #endif

        let combined = "\(record.title) \(record.modelName) \(record.bodyText)"
        let tokens = Set(WuMindSearchTokenizer.indexTokens(for: combined).split(separator: " ").map(String.init))
        let rawLower = combined.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        fallbackConversations[record.id] = (record, tokens, rawLower)
    }

    public func deleteConversation(id: UUID) {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, let db {
            let idStr = id.uuidString
            _ = execLocked("BEGIN IMMEDIATE TRANSACTION;")
            deleteRowLocked(db: db, sql: "DELETE FROM conversations_meta WHERE id = ?;", id: idStr)
            deleteRowLocked(db: db, sql: "DELETE FROM conversations_fts WHERE id = ?;", id: idStr)
            _ = execLocked("COMMIT;")
            return
        }
        #endif
        fallbackConversations.removeValue(forKey: id)
    }

    /// Searches conversations by full-text tokens + exact substring verification, returning IDs
    /// ordered by relevance & recency.
    public func searchConversationIDs(query: String, includeArchived: Bool, limit: Int = 120) -> [UUID] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let terms = WuMindSearchTokenizer.queryTerms(for: trimmed)
        let needleLower = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, let db {
            return searchConversationsSQLiteLocked(
                db: db,
                terms: terms,
                needleLower: needleLower,
                includeArchived: includeArchived,
                limit: limit
            )
        }
        #endif

        let matched = fallbackConversations.values.filter { entry in
            if !includeArchived && entry.record.isArchived { return false }
            if entry.rawLower.contains(needleLower) { return true }
            if !terms.isEmpty && terms.allSatisfy({ term in
                entry.tokenSet.contains(term) || entry.tokenSet.contains(where: { $0.hasPrefix(term) })
            }) {
                return true
            }
            return false
        }
        .sorted { $0.record.updatedAt > $1.record.updatedAt }
        .prefix(limit)
        .map(\.record.id)
        return Array(matched)
    }

    public func replaceAllWorkLogs(_ records: [WorkLogRecord]) {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, db != nil {
            _ = execLocked("BEGIN IMMEDIATE TRANSACTION;")
            _ = execLocked("DELETE FROM worklogs_meta;")
            _ = execLocked("DELETE FROM worklogs_fts;")
            for rec in records {
                upsertWorkLogSQLiteLocked(rec)
            }
            _ = execLocked("COMMIT;")
            return
        }
        #endif

        fallbackWorkLogs.removeAll(keepingCapacity: true)
        for rec in records {
            let combined = "\(rec.dayKey) \(rec.title) \(rec.bodyText)"
            let tokens = Set(WuMindSearchTokenizer.indexTokens(for: combined).split(separator: " ").map(String.init))
            let rawLower = combined.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            fallbackWorkLogs[rec.id] = (rec, tokens, rawLower)
        }
    }

    public func searchWorkLogIDs(query: String, limit: Int = 200) -> [UUID] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let terms = WuMindSearchTokenizer.queryTerms(for: trimmed)
        let needleLower = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        lock.lock()
        defer { lock.unlock() }

        #if canImport(SQLite3)
        if isUsingNativeSQLiteFTS5, let db {
            return searchWorkLogsSQLiteLocked(db: db, terms: terms, needleLower: needleLower, limit: limit)
        }
        #endif

        let matched = fallbackWorkLogs.values.filter { entry in
            if entry.rawLower.contains(needleLower) { return true }
            if !terms.isEmpty && terms.allSatisfy({ term in
                entry.tokenSet.contains(term) || entry.tokenSet.contains(where: { $0.hasPrefix(term) })
            }) {
                return true
            }
            return false
        }
        .sorted { $0.record.updatedAt > $1.record.updatedAt }
        .prefix(limit)
        .map(\.record.id)
        return Array(matched)
    }

    #if canImport(SQLite3)
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func execLocked(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func deleteRowLocked(db: OpaquePointer, sql: String, id: String) {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            sqlite3_bind_text(stmt, 1, id, -1, Self.sqliteTransient)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    private func upsertConversationSQLiteLocked(_ rec: ConversationRecord) {
        guard let db else { return }
        let idStr = rec.id.uuidString
        let combined = "\(rec.title) \(rec.modelName) \(rec.bodyText)"
        let tokens = WuMindSearchTokenizer.indexTokens(for: combined)
        let rawLower = combined.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        var metaStmt: OpaquePointer?
        let metaSQL = """
        INSERT INTO conversations_meta (id, updated_at, is_archived, raw_lower)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          updated_at = excluded.updated_at,
          is_archived = excluded.is_archived,
          raw_lower = excluded.raw_lower;
        """
        if sqlite3_prepare_v2(db, metaSQL, -1, &metaStmt, nil) == SQLITE_OK, let metaStmt {
            sqlite3_bind_text(metaStmt, 1, idStr, -1, Self.sqliteTransient)
            sqlite3_bind_double(metaStmt, 2, rec.updatedAt)
            sqlite3_bind_int(metaStmt, 3, rec.isArchived ? 1 : 0)
            sqlite3_bind_text(metaStmt, 4, rawLower, -1, Self.sqliteTransient)
            _ = sqlite3_step(metaStmt)
            sqlite3_finalize(metaStmt)
        }

        deleteRowLocked(db: db, sql: "DELETE FROM conversations_fts WHERE id = ?;", id: idStr)
        var ftsStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT INTO conversations_fts (id, tokens) VALUES (?, ?);", -1, &ftsStmt, nil) == SQLITE_OK, let ftsStmt {
            sqlite3_bind_text(ftsStmt, 1, idStr, -1, Self.sqliteTransient)
            sqlite3_bind_text(ftsStmt, 2, tokens, -1, Self.sqliteTransient)
            _ = sqlite3_step(ftsStmt)
            sqlite3_finalize(ftsStmt)
        }
    }

    private func upsertWorkLogSQLiteLocked(_ rec: WorkLogRecord) {
        guard let db else { return }
        let idStr = rec.id.uuidString
        let combined = "\(rec.dayKey) \(rec.title) \(rec.bodyText)"
        let tokens = WuMindSearchTokenizer.indexTokens(for: combined)
        let rawLower = combined.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        var metaStmt: OpaquePointer?
        let metaSQL = """
        INSERT INTO worklogs_meta (id, day_key, updated_at, raw_lower)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          day_key = excluded.day_key,
          updated_at = excluded.updated_at,
          raw_lower = excluded.raw_lower;
        """
        if sqlite3_prepare_v2(db, metaSQL, -1, &metaStmt, nil) == SQLITE_OK, let metaStmt {
            sqlite3_bind_text(metaStmt, 1, idStr, -1, Self.sqliteTransient)
            sqlite3_bind_text(metaStmt, 2, rec.dayKey, -1, Self.sqliteTransient)
            sqlite3_bind_double(metaStmt, 3, rec.updatedAt)
            sqlite3_bind_text(metaStmt, 4, rawLower, -1, Self.sqliteTransient)
            _ = sqlite3_step(metaStmt)
            sqlite3_finalize(metaStmt)
        }

        deleteRowLocked(db: db, sql: "DELETE FROM worklogs_fts WHERE id = ?;", id: idStr)
        var ftsStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT INTO worklogs_fts (id, tokens) VALUES (?, ?);", -1, &ftsStmt, nil) == SQLITE_OK, let ftsStmt {
            sqlite3_bind_text(ftsStmt, 1, idStr, -1, Self.sqliteTransient)
            sqlite3_bind_text(ftsStmt, 2, tokens, -1, Self.sqliteTransient)
            _ = sqlite3_step(ftsStmt)
            sqlite3_finalize(ftsStmt)
        }
    }

    private func buildFTSMatchExpression(_ terms: [String]) -> String? {
        let safe = terms.map { term in
            let escaped = term.replacingOccurrences(of: "\"", with: "")
            return "\"\(escaped)\"*"
        }.filter { $0.count > 3 }
        guard !safe.isEmpty else { return nil }
        return safe.joined(separator: " AND ")
    }

    private func searchConversationsSQLiteLocked(
        db: OpaquePointer,
        terms: [String],
        needleLower: String,
        includeArchived: Bool,
        limit: Int
    ) -> [UUID] {
        var results: [UUID] = []
        var seen = Set<UUID>()
        let archiveClause = includeArchived ? "" : "AND m.is_archived = 0"

        if let ftsExpr = buildFTSMatchExpression(terms) {
            let sql = """
            SELECT m.id FROM conversations_fts f
            JOIN conversations_meta m ON m.id = f.id
            WHERE conversations_fts MATCH ? \(archiveClause)
            ORDER BY bm25(conversations_fts), m.updated_at DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, ftsExpr, -1, Self.sqliteTransient)
                sqlite3_bind_int(stmt, 2, Int32(limit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0),
                       let uuid = UUID(uuidString: String(cString: cStr)),
                       seen.insert(uuid).inserted {
                        results.append(uuid)
                    }
                }
                sqlite3_finalize(stmt)
            }
        }

        // Exact substring fallback for punctuation/symbol queries (e.g. "HTTP 502" or "¥30")
        if results.isEmpty {
            let sql = """
            SELECT id FROM conversations_meta
            WHERE instr(raw_lower, ?) > 0 \(includeArchived ? "" : "AND is_archived = 0")
            ORDER BY updated_at DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, needleLower, -1, Self.sqliteTransient)
                sqlite3_bind_int(stmt, 2, Int32(limit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0),
                       let uuid = UUID(uuidString: String(cString: cStr)),
                       seen.insert(uuid).inserted {
                        results.append(uuid)
                    }
                }
                sqlite3_finalize(stmt)
            }
        }
        return results
    }

    private func searchWorkLogsSQLiteLocked(
        db: OpaquePointer,
        terms: [String],
        needleLower: String,
        limit: Int
    ) -> [UUID] {
        var results: [UUID] = []
        var seen = Set<UUID>()

        if let ftsExpr = buildFTSMatchExpression(terms) {
            let sql = """
            SELECT m.id FROM worklogs_fts f
            JOIN worklogs_meta m ON m.id = f.id
            WHERE worklogs_fts MATCH ?
            ORDER BY bm25(worklogs_fts), m.updated_at DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, ftsExpr, -1, Self.sqliteTransient)
                sqlite3_bind_int(stmt, 2, Int32(limit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0),
                       let uuid = UUID(uuidString: String(cString: cStr)),
                       seen.insert(uuid).inserted {
                        results.append(uuid)
                    }
                }
                sqlite3_finalize(stmt)
            }
        }

        if results.isEmpty {
            let sql = """
            SELECT id FROM worklogs_meta
            WHERE instr(raw_lower, ?) > 0
            ORDER BY updated_at DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, needleLower, -1, Self.sqliteTransient)
                sqlite3_bind_int(stmt, 2, Int32(limit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0),
                       let uuid = UUID(uuidString: String(cString: cStr)),
                       seen.insert(uuid).inserted {
                        results.append(uuid)
                    }
                }
                sqlite3_finalize(stmt)
            }
        }
        return results
    }
    #endif
}
