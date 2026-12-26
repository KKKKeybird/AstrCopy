import Foundation
import SQLite3

// Each worker owns one connection. Paths are encoded inside a binary key so
// case and Unicode differences in source names do not alias in Swift collections.
final class Journal {
    private let db: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ url: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw CopyIssue("无法打开本地任务记录")
        }
        db = handle
        try exec("PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS items (key BLOB PRIMARY KEY, state BLOB NOT NULL)")
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private var failure: CopyIssue {
        CopyIssue("任务记录写入或读取失败 · " + String(cString: sqlite3_errmsg(db)))
    }

    private func statement(_ sql: String, _ key: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure }
        do { try bind(Data(key.utf8), to: stmt, index: 1) }
        catch { sqlite3_finalize(stmt); throw error }
        return stmt
    }

    private func bind(_ data: Data, to stmt: OpaquePointer, index: Int32) throws {
        let result = data.withUnsafeBytes {
            sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), transient)
        }
        guard result == SQLITE_OK else { throw failure }
    }

    func get<T: Decodable>(_ key: String) throws -> T? {
        let stmt = try statement("SELECT state FROM items WHERE key=?", key)
        defer { sqlite3_finalize(stmt) }
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let bytes = sqlite3_column_blob(stmt, 0) else { throw failure }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            return try PropertyListDecoder().decode(T.self, from: data)
        default: throw failure
        }
    }

    func put<T: Encodable>(_ key: String, _ value: T) throws {
        let stmt = try statement("INSERT OR REPLACE INTO items VALUES (?, ?)", key)
        defer { sqlite3_finalize(stmt) }
        try bind(PropertyListEncoder().encode(value), to: stmt, index: 2)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }
}
