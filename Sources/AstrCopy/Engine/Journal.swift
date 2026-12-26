import Foundation
import SQLite3

/// One connection per worker, one database per job. SQL is static, all user
/// paths and payloads are parameters. WAL lets the results view read while the
/// worker is writing. The database is always kept on the local disk.
final class Journal {
    private let db: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var statements: [String: OpaquePointer] = [:]
    private let encoder = PropertyListEncoder()
    private let decoder = PropertyListDecoder()

    init(_ url: URL, readOnly: Bool = false) throws {
        var handle: OpaquePointer?
        let flags =
            (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOFOLLOW
        let path = try Disk.canonical(url.deletingLastPathComponent()).appending(component: url.lastPathComponent)
            .path
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw CopyIssue("无法打开本地任务记录")
        }
        db = handle
        sqlite3_busy_timeout(db, 5000)
        try exec("PRAGMA trusted_schema=OFF")
        if !readOnly {
            try exec(
                """
                PRAGMA journal_mode=WAL;
                PRAGMA synchronous=FULL;
                CREATE TABLE IF NOT EXISTS items (key TEXT PRIMARY KEY, state BLOB NOT NULL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS plan (id INTEGER PRIMARY KEY, body BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS results (id INTEGER PRIMARY KEY, status TEXT NOT NULL, body BLOB NOT NULL);
                CREATE INDEX IF NOT EXISTS byStatus ON results(status, id);
                """)
        }
    }

    deinit {
        for stmt in statements.values { sqlite3_finalize(stmt) }
        sqlite3_close(db)
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private var failure: CopyIssue {
        if sqlite3_errcode(db) == SQLITE_FULL { return CopyIssue("本机任务记录空间不足，请先为 Mac 腾出空间。") }
        return CopyIssue("任务记录写入或读取失败 · " + String(cString: sqlite3_errmsg(db)))
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        if let stmt = statements[sql] {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            return stmt
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure }
        statements[sql] = stmt
        return stmt
    }

    private func bind(_ value: String, to stmt: OpaquePointer, index: Int32) throws {
        guard sqlite3_bind_text(stmt, index, value, -1, transient) == SQLITE_OK else { throw failure }
    }

    private func blob<T: Encodable>(_ value: T, to stmt: OpaquePointer, index: Int32) throws {
        let data = try encoder.encode(value)
        let result = data.withUnsafeBytes {
            sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), transient)
        }
        guard result == SQLITE_OK else { throw failure }
    }

    private func row<T: Decodable>(_ stmt: OpaquePointer) throws -> T? {
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let bytes = sqlite3_column_blob(stmt, 0) else { throw failure }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            return try decoder.decode(T.self, from: data)
        default: throw failure
        }
    }

    func get<T: Decodable>(_ key: String) throws -> T? {
        let stmt = try statement("SELECT state FROM items WHERE key=?")
        defer { sqlite3_reset(stmt) }
        try bind(key, to: stmt, index: 1)
        return try row(stmt)
    }

    func put<T: Encodable>(_ key: String, _ value: T) throws {
        let stmt = try statement("INSERT OR REPLACE INTO items VALUES (?, ?)")
        try bind(key, to: stmt, index: 1)
        try blob(value, to: stmt, index: 2)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    func add(_ item: PlanItem) throws {
        let stmt = try statement("INSERT INTO plan VALUES (?,?)")
        sqlite3_bind_int64(stmt, 1, item.id)
        try blob(item, to: stmt, index: 2)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    func page(after id: Int64) throws -> [PlanItem] {
        let stmt = try statement("SELECT body FROM plan WHERE id>? ORDER BY id LIMIT 128")
        defer { sqlite3_reset(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        var items: [PlanItem] = []
        while let item: PlanItem = try row(stmt) { items.append(item) }
        return items
    }

    func priorResult(_ id: Int64) throws -> ResultRow? {
        let stmt = try statement("SELECT body FROM results WHERE id=?")
        defer { sqlite3_reset(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        return try row(stmt)
    }

    func clearResult(_ id: Int64) throws {
        let stmt = try statement("DELETE FROM results WHERE id=?")
        sqlite3_bind_int64(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    func record(_ result: ResultRow) throws {
        let stmt = try statement("INSERT OR REPLACE INTO results VALUES (?,?,?)")
        sqlite3_bind_int64(stmt, 1, result.id)
        try bind(result.status.rawValue, to: stmt, index: 2)
        try blob(result, to: stmt, index: 3)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    func results(status: ResultRow.Status? = nil, after id: Int64 = 0, limit: Int32 = 100) throws -> [ResultRow] {
        let sql =
            status == nil
            ? "SELECT body FROM results WHERE id>? ORDER BY id LIMIT ?"
            : "SELECT body FROM results WHERE id>? AND status=? ORDER BY id LIMIT ?"
        let stmt = try statement(sql)
        defer { sqlite3_reset(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        if let status { try bind(status.rawValue, to: stmt, index: 2) }
        sqlite3_bind_int(stmt, status == nil ? 2 : 3, limit)
        var rows: [ResultRow] = []
        while let result: ResultRow = try row(stmt) { rows.append(result) }
        return rows
    }

    func compact() throws {
        try exec("BEGIN IMMEDIATE; DELETE FROM items; DELETE FROM plan; COMMIT; VACUUM")
    }
}
