import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

public enum SQLiteDatabaseError: LocalizedError, Equatable, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let detail):
            return "Datenbank konnte nicht geöffnet werden: \(detail)"
        case .prepareFailed(let detail):
            return "SQLite-Abfrage konnte nicht vorbereitet werden: \(detail)"
        case .executionFailed(let detail):
            return "SQLite-Operation fehlgeschlagen: \(detail)"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-sichere SQLite3-Persistenzschicht mit FTS5-Volltextindex, `PRAGMA secure_delete = ON`
/// und striktem `INSERT ... ON CONFLICT(id) DO UPDATE` (ADR-01 gegen `ON DELETE CASCADE`-Datenverlust).
public final class SQLiteDatabase: @unchecked Sendable {
    private let lock = NSLock()
    private var dbHandle: OpaquePointer?

    public init(databasePath: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unbekannter Fehler (\(rc))"
            if let handle { sqlite3_close(handle) }
            throw SQLiteDatabaseError.openFailed(msg)
        }
        self.dbHandle = opened
        try configurePragmasAndSchema()
    }

    deinit {
        lock.lock()
        if let handle = dbHandle {
            sqlite3_close_v2(handle)
            dbHandle = nil
        }
        lock.unlock()
    }

    private func configurePragmasAndSchema() throws {
        try withLock { db in
            try execRaw(db, sql: "PRAGMA foreign_keys = ON;")
            try execRaw(db, sql: "PRAGMA secure_delete = ON;")
            try execRaw(db, sql: "PRAGMA busy_timeout = 5000;")

            try execRaw(
                db,
                sql: """
                CREATE TABLE IF NOT EXISTS chats (
                    id TEXT PRIMARY KEY NOT NULL,
                    title TEXT NOT NULL,
                    server_profile_id TEXT,
                    model_name TEXT NOT NULL,
                    persona_id TEXT,
                    system_prompt_override TEXT,
                    num_ctx INTEGER NOT NULL DEFAULT 8192,
                    temperature REAL NOT NULL DEFAULT 0.7,
                    keep_alive TEXT NOT NULL DEFAULT '5m',
                    thinking_enabled INTEGER NOT NULL DEFAULT 1,
                    is_pinned INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                );
                """
            )
            try execRaw(
                db,
                sql: "CREATE INDEX IF NOT EXISTS idx_chats_pinned_updated ON chats(is_pinned DESC, updated_at DESC);"
            )

            try execRaw(
                db,
                sql: """
                CREATE TABLE IF NOT EXISTS messages (
                    id TEXT PRIMARY KEY NOT NULL,
                    chat_id TEXT NOT NULL,
                    order_index INTEGER NOT NULL,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    thinking TEXT NOT NULL DEFAULT '',
                    attachments_json TEXT NOT NULL DEFAULT '[]',
                    created_at INTEGER NOT NULL,
                    tokens_per_second REAL,
                    eval_count INTEGER,
                    prompt_eval_count INTEGER,
                    total_duration_ms INTEGER,
                    is_error INTEGER NOT NULL DEFAULT 0,
                    FOREIGN KEY(chat_id) REFERENCES chats(id) ON DELETE CASCADE
                );
                """
            )
            try execRaw(
                db,
                sql: "CREATE INDEX IF NOT EXISTS idx_messages_chat_order ON messages(chat_id, order_index ASC);"
            )

            try execRaw(
                db,
                sql: """
                CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
                    message_id UNINDEXED,
                    chat_id UNINDEXED,
                    content,
                    thinking
                );
                """
            )

            try execRaw(
                db,
                sql: """
                CREATE TABLE IF NOT EXISTS personas (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    description TEXT NOT NULL,
                    system_prompt TEXT NOT NULL,
                    default_temperature REAL,
                    is_built_in INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL
                );
                """
            )
        }
    }

    // MARK: - Chats

    public func upsertChat(_ chat: ChatEntity) throws {
        let sql = """
        INSERT INTO chats (
            id, title, server_profile_id, model_name, persona_id, system_prompt_override,
            num_ctx, temperature, keep_alive, thinking_enabled, is_pinned, created_at, updated_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            server_profile_id = excluded.server_profile_id,
            model_name = excluded.model_name,
            persona_id = excluded.persona_id,
            system_prompt_override = excluded.system_prompt_override,
            num_ctx = excluded.num_ctx,
            temperature = excluded.temperature,
            keep_alive = excluded.keep_alive,
            thinking_enabled = excluded.thinking_enabled,
            is_pinned = excluded.is_pinned,
            created_at = excluded.created_at,
            updated_at = excluded.updated_at;
        """
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: chat.id)
            bindText(stmt, index: 2, value: chat.title)
            bindOptionalText(stmt, index: 3, value: chat.serverProfileId)
            bindText(stmt, index: 4, value: chat.modelName)
            bindOptionalText(stmt, index: 5, value: chat.personaId)
            bindOptionalText(stmt, index: 6, value: chat.systemPromptOverride)
            sqlite3_bind_int64(stmt, 7, Int64(chat.numCtx))
            sqlite3_bind_double(stmt, 8, chat.temperature)
            bindText(stmt, index: 9, value: chat.keepAlive)
            sqlite3_bind_int(stmt, 10, chat.thinkingEnabled ? 1 : 0)
            sqlite3_bind_int(stmt, 11, chat.isPinned ? 1 : 0)
            sqlite3_bind_int64(stmt, 12, chat.createdAt)
            sqlite3_bind_int64(stmt, 13, chat.updatedAt)
            try stepDone(db, stmt: stmt)
        }
    }

    public func fetchAllChats() throws -> [ChatEntity] {
        let sql = "SELECT * FROM chats ORDER BY is_pinned DESC, updated_at DESC;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            var results: [ChatEntity] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(readChatRow(stmt))
            }
            return results
        }
    }

    public func fetchChat(byId chatId: String) throws -> ChatEntity? {
        let sql = "SELECT * FROM chats WHERE id = ?1 LIMIT 1;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: chatId)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return readChatRow(stmt)
            }
            return nil
        }
    }

    public func updateChatTitle(chatId: String, title: String, updatedAt: Int64 = ChatEntity.nowEpochMs()) throws {
        let sql = "UPDATE chats SET title = ?1, updated_at = ?2 WHERE id = ?3;"
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: title)
            sqlite3_bind_int64(stmt, 2, updatedAt)
            bindText(stmt, index: 3, value: chatId)
            try stepDone(db, stmt: stmt)
        }
    }

    public func setChatPinned(chatId: String, pinned: Bool) throws {
        let sql = "UPDATE chats SET is_pinned = ?1 WHERE id = ?2;"
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, pinned ? 1 : 0)
            bindText(stmt, index: 2, value: chatId)
            try stepDone(db, stmt: stmt)
        }
    }

    public func touchChat(chatId: String, updatedAt: Int64 = ChatEntity.nowEpochMs()) throws {
        let sql = "UPDATE chats SET updated_at = ?1 WHERE id = ?2;"
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, updatedAt)
            bindText(stmt, index: 2, value: chatId)
            try stepDone(db, stmt: stmt)
        }
    }

    public func fetchExpiredUnpinnedChats(cutoffEpochMs: Int64) throws -> [ChatEntity] {
        let sql = "SELECT * FROM chats WHERE is_pinned = 0 AND updated_at < ?1;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, cutoffEpochMs)
            var list: [ChatEntity] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                list.append(readChatRow(stmt))
            }
            return list
        }
    }

    public func deleteChat(byId chatId: String) throws {
        try withLock { db in
            try inTransaction(db) {
                let ftsStmt = try prepare(db, sql: "DELETE FROM messages_fts WHERE chat_id = ?1;")
                defer { sqlite3_finalize(ftsStmt) }
                bindText(ftsStmt, index: 1, value: chatId)
                try stepDone(db, stmt: ftsStmt)

                let chatStmt = try prepare(db, sql: "DELETE FROM chats WHERE id = ?1;")
                defer { sqlite3_finalize(chatStmt) }
                bindText(chatStmt, index: 1, value: chatId)
                try stepDone(db, stmt: chatStmt)
            }
        }
    }

    public func deleteAllChats() throws {
        try withLock { db in
            try inTransaction(db) {
                try execRaw(db, sql: "DELETE FROM messages_fts;")
                try execRaw(db, sql: "DELETE FROM chats;")
            }
        }
    }

    public func searchChats(query: String) throws -> [ChatEntity] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try fetchAllChats()
        }
        let ftsQuery = Self.buildSafeFts5Query(from: trimmed)
        return try withLock { db in
            if !ftsQuery.isEmpty {
                let sql = """
                SELECT DISTINCT c.* FROM chats c
                LEFT JOIN messages m ON m.chat_id = c.id
                WHERE c.title LIKE '%' || ?1 || '%'
                   OR c.id IN (SELECT chat_id FROM messages_fts WHERE messages_fts MATCH ?2)
                   OR m.content LIKE '%' || ?1 || '%'
                ORDER BY c.is_pinned DESC, c.updated_at DESC;
                """
                let stmt = try prepare(db, sql: sql)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, index: 1, value: trimmed)
                bindText(stmt, index: 2, value: ftsQuery)
                var results: [ChatEntity] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    results.append(readChatRow(stmt))
                }
                return results
            } else {
                let sql = """
                SELECT DISTINCT c.* FROM chats c
                LEFT JOIN messages m ON m.chat_id = c.id
                WHERE c.title LIKE '%' || ?1 || '%'
                   OR m.content LIKE '%' || ?1 || '%'
                ORDER BY c.is_pinned DESC, c.updated_at DESC;
                """
                let stmt = try prepare(db, sql: sql)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, index: 1, value: trimmed)
                var results: [ChatEntity] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    results.append(readChatRow(stmt))
                }
                return results
            }
        }
    }

    public static func buildSafeFts5Query(from raw: String) -> String {
        let tokens = raw
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return "" }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }

    // MARK: - Messages & FTS5

    public func fetchMessages(forChatId chatId: String) throws -> [MessageEntity] {
        let sql = "SELECT * FROM messages WHERE chat_id = ?1 ORDER BY order_index ASC;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: chatId)
            var list: [MessageEntity] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                list.append(readMessageRow(stmt))
            }
            return list
        }
    }

    public func nextOrderIndex(forChatId chatId: String) throws -> Int {
        let sql = "SELECT COALESCE(MAX(order_index), -1) + 1 FROM messages WHERE chat_id = ?1;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: chatId)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int64(stmt, 0))
            }
            return 0
        }
    }

    public func upsertMessageWithFts(_ message: MessageEntity) throws {
        let upsertSql = """
        INSERT INTO messages (
            id, chat_id, order_index, role, content, thinking, attachments_json,
            created_at, tokens_per_second, eval_count, prompt_eval_count, total_duration_ms, is_error
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
        ON CONFLICT(id) DO UPDATE SET
            chat_id = excluded.chat_id,
            order_index = excluded.order_index,
            role = excluded.role,
            content = excluded.content,
            thinking = excluded.thinking,
            attachments_json = excluded.attachments_json,
            created_at = excluded.created_at,
            tokens_per_second = excluded.tokens_per_second,
            eval_count = excluded.eval_count,
            prompt_eval_count = excluded.prompt_eval_count,
            total_duration_ms = excluded.total_duration_ms,
            is_error = excluded.is_error;
        """
        try withLock { db in
            try inTransaction(db) {
                let stmt = try prepare(db, sql: upsertSql)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, index: 1, value: message.id)
                bindText(stmt, index: 2, value: message.chatId)
                sqlite3_bind_int64(stmt, 3, Int64(message.orderIndex))
                bindText(stmt, index: 4, value: message.role)
                bindText(stmt, index: 5, value: message.content)
                bindText(stmt, index: 6, value: message.thinking)
                bindText(stmt, index: 7, value: message.attachmentsJson)
                sqlite3_bind_int64(stmt, 8, message.createdAt)
                bindOptionalDouble(stmt, index: 9, value: message.tokensPerSecond)
                bindOptionalInt(stmt, index: 10, value: message.evalCount)
                bindOptionalInt(stmt, index: 11, value: message.promptEvalCount)
                bindOptionalInt64(stmt, index: 12, value: message.totalDurationMs)
                sqlite3_bind_int(stmt, 13, message.isError ? 1 : 0)
                try stepDone(db, stmt: stmt)

                let delFts = try prepare(db, sql: "DELETE FROM messages_fts WHERE message_id = ?1;")
                defer { sqlite3_finalize(delFts) }
                bindText(delFts, index: 1, value: message.id)
                try stepDone(db, stmt: delFts)

                let insFts = try prepare(
                    db,
                    sql: "INSERT INTO messages_fts (message_id, chat_id, content, thinking) VALUES (?1, ?2, ?3, ?4);"
                )
                defer { sqlite3_finalize(insFts) }
                bindText(insFts, index: 1, value: message.id)
                bindText(insFts, index: 2, value: message.chatId)
                bindText(insFts, index: 3, value: message.content)
                bindText(insFts, index: 4, value: message.thinking)
                try stepDone(db, stmt: insFts)
            }
        }
    }

    public func truncateMessages(chatId: String, fromOrderIndex: Int) throws {
        try withLock { db in
            try inTransaction(db) {
                let idsStmt = try prepare(
                    db,
                    sql: "SELECT id FROM messages WHERE chat_id = ?1 AND order_index >= ?2;"
                )
                var ids: [String] = []
                do {
                    defer { sqlite3_finalize(idsStmt) }
                    bindText(idsStmt, index: 1, value: chatId)
                    sqlite3_bind_int64(idsStmt, 2, Int64(fromOrderIndex))
                    while sqlite3_step(idsStmt) == SQLITE_ROW {
                        ids.append(columnText(idsStmt, index: 0))
                    }
                }

                for msgId in ids {
                    let delFts = try prepare(db, sql: "DELETE FROM messages_fts WHERE message_id = ?1;")
                    defer { sqlite3_finalize(delFts) }
                    bindText(delFts, index: 1, value: msgId)
                    try stepDone(db, stmt: delFts)
                }

                let delMsg = try prepare(
                    db,
                    sql: "DELETE FROM messages WHERE chat_id = ?1 AND order_index >= ?2;"
                )
                defer { sqlite3_finalize(delMsg) }
                bindText(delMsg, index: 1, value: chatId)
                sqlite3_bind_int64(delMsg, 2, Int64(fromOrderIndex))
                try stepDone(db, stmt: delMsg)
            }
        }
    }

    public func deleteAllMessages(forChatId chatId: String) throws {
        try withLock { db in
            try inTransaction(db) {
                let delFts = try prepare(db, sql: "DELETE FROM messages_fts WHERE chat_id = ?1;")
                defer { sqlite3_finalize(delFts) }
                bindText(delFts, index: 1, value: chatId)
                try stepDone(db, stmt: delFts)

                let delMsg = try prepare(db, sql: "DELETE FROM messages WHERE chat_id = ?1;")
                defer { sqlite3_finalize(delMsg) }
                bindText(delMsg, index: 1, value: chatId)
                try stepDone(db, stmt: delMsg)
            }
        }
    }

    // MARK: - Personas

    public func insertPersonasIgnore(_ personas: [PersonaEntity]) throws {
        let sql = """
        INSERT OR IGNORE INTO personas (
            id, name, description, system_prompt, default_temperature, is_built_in, created_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7);
        """
        try withLock { db in
            try inTransaction(db) {
                for persona in personas {
                    let stmt = try prepare(db, sql: sql)
                    defer { sqlite3_finalize(stmt) }
                    bindText(stmt, index: 1, value: persona.id)
                    bindText(stmt, index: 2, value: persona.name)
                    bindText(stmt, index: 3, value: persona.description)
                    bindText(stmt, index: 4, value: persona.systemPrompt)
                    bindOptionalDouble(stmt, index: 5, value: persona.defaultTemperature)
                    sqlite3_bind_int(stmt, 6, persona.isBuiltIn ? 1 : 0)
                    sqlite3_bind_int64(stmt, 7, persona.createdAt)
                    try stepDone(db, stmt: stmt)
                }
            }
        }
    }

    public func upsertPersona(_ persona: PersonaEntity) throws {
        let sql = """
        INSERT INTO personas (
            id, name, description, system_prompt, default_temperature, is_built_in, created_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            description = excluded.description,
            system_prompt = excluded.system_prompt,
            default_temperature = excluded.default_temperature,
            is_built_in = excluded.is_built_in,
            created_at = excluded.created_at;
        """
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: persona.id)
            bindText(stmt, index: 2, value: persona.name)
            bindText(stmt, index: 3, value: persona.description)
            bindText(stmt, index: 4, value: persona.systemPrompt)
            bindOptionalDouble(stmt, index: 5, value: persona.defaultTemperature)
            sqlite3_bind_int(stmt, 6, persona.isBuiltIn ? 1 : 0)
            sqlite3_bind_int64(stmt, 7, persona.createdAt)
            try stepDone(db, stmt: stmt)
        }
    }

    public func fetchAllPersonas() throws -> [PersonaEntity] {
        let sql = "SELECT * FROM personas ORDER BY is_built_in DESC, name ASC;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            var list: [PersonaEntity] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                list.append(readPersonaRow(stmt))
            }
            return list
        }
    }

    public func fetchPersona(byId id: String) throws -> PersonaEntity? {
        let sql = "SELECT * FROM personas WHERE id = ?1 LIMIT 1;"
        return try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return readPersonaRow(stmt)
            }
            return nil
        }
    }

    public func deleteCustomPersona(byId id: String) throws {
        let sql = "DELETE FROM personas WHERE id = ?1 AND is_built_in = 0;"
        try withLock { db in
            let stmt = try prepare(db, sql: sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            try stepDone(db, stmt: stmt)
        }
    }

    // MARK: - Low-Level Helpers

    private func withLock<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard let db = dbHandle else {
            throw SQLiteDatabaseError.openFailed("Datenbankverbindung bereits geschlossen.")
        }
        return try body(db)
    }

    private func inTransaction<T>(_ db: OpaquePointer, _ body: () throws -> T) throws -> T {
        try execRaw(db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try body()
            try execRaw(db, sql: "COMMIT;")
            return result
        } catch {
            _ = try? execRaw(db, sql: "ROLLBACK;")
            throw error
        }
    }

    private func execRaw(_ db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let detail = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            throw SQLiteDatabaseError.executionFailed(detail)
        }
    }

    private func prepare(_ db: OpaquePointer, sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let prepared = stmt else {
            let detail = String(cString: sqlite3_errmsg(db))
            throw SQLiteDatabaseError.prepareFailed(detail)
        }
        return prepared
    }

    private func stepDone(_ db: OpaquePointer, stmt: OpaquePointer) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            let detail = String(cString: sqlite3_errmsg(db))
            throw SQLiteDatabaseError.executionFailed(detail)
        }
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            bindText(stmt, index: index, value: value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
        if let value {
            sqlite3_bind_int64(stmt, index, Int64(value))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalInt64(_ stmt: OpaquePointer, index: Int32, value: Int64?) {
        if let value {
            sqlite3_bind_int64(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer, index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func columnOptionalText(_ stmt: OpaquePointer, index: Int32) -> String? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    private func columnOptionalDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return sqlite3_column_double(stmt, index)
    }

    private func columnOptionalInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return Int(sqlite3_column_int64(stmt, index))
    }

    private func columnOptionalInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return sqlite3_column_int64(stmt, index)
    }

    private func readChatRow(_ stmt: OpaquePointer) -> ChatEntity {
        ChatEntity(
            id: columnText(stmt, index: 0),
            title: columnText(stmt, index: 1),
            serverProfileId: columnOptionalText(stmt, index: 2),
            modelName: columnText(stmt, index: 3),
            personaId: columnOptionalText(stmt, index: 4),
            systemPromptOverride: columnOptionalText(stmt, index: 5),
            numCtx: Int(sqlite3_column_int64(stmt, 6)),
            temperature: sqlite3_column_double(stmt, 7),
            keepAlive: columnText(stmt, index: 8),
            thinkingEnabled: sqlite3_column_int(stmt, 9) != 0,
            isPinned: sqlite3_column_int(stmt, 10) != 0,
            createdAt: sqlite3_column_int64(stmt, 11),
            updatedAt: sqlite3_column_int64(stmt, 12)
        )
    }

    private func readMessageRow(_ stmt: OpaquePointer) -> MessageEntity {
        MessageEntity(
            id: columnText(stmt, index: 0),
            chatId: columnText(stmt, index: 1),
            orderIndex: Int(sqlite3_column_int64(stmt, 2)),
            role: columnText(stmt, index: 3),
            content: columnText(stmt, index: 4),
            thinking: columnText(stmt, index: 5),
            attachmentsJson: columnText(stmt, index: 6),
            createdAt: sqlite3_column_int64(stmt, 7),
            tokensPerSecond: columnOptionalDouble(stmt, index: 8),
            evalCount: columnOptionalInt(stmt, index: 9),
            promptEvalCount: columnOptionalInt(stmt, index: 10),
            totalDurationMs: columnOptionalInt64(stmt, index: 11),
            isError: sqlite3_column_int(stmt, 12) != 0
        )
    }

    private func readPersonaRow(_ stmt: OpaquePointer) -> PersonaEntity {
        PersonaEntity(
            id: columnText(stmt, index: 0),
            name: columnText(stmt, index: 1),
            description: columnText(stmt, index: 2),
            systemPrompt: columnText(stmt, index: 3),
            defaultTemperature: columnOptionalDouble(stmt, index: 4),
            isBuiltIn: sqlite3_column_int(stmt, 5) != 0,
            createdAt: sqlite3_column_int64(stmt, 6)
        )
    }
}
