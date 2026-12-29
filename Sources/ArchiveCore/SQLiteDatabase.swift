import Foundation
import SQLite3

public enum SQLiteValue: Sendable {
    case null, integer(Int64), real(Double), text(String)
}

public struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    public func int(_ column: Int32) -> Int64? {
        isNull(column) ? nil : sqlite3_column_int64(statement, column)
    }

    public func double(_ column: Int32) -> Double? {
        isNull(column) ? nil : sqlite3_column_double(statement, column)
    }

    public func text(_ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(statement, column) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    public func data(_ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    private func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(statement, column) == SQLITE_NULL
    }
}

/// Every failure becomes `ImportError.unreadable` with SQLite's code and nothing else.
public final class SQLiteDatabase {
    private var handle: OpaquePointer?
    /// Prepared statements by SQL text. One in use is taken out, so nested use of the same SQL is safe.
    private var idle: [String: OpaquePointer] = [:]

    public init(url: URL, readOnly: Bool) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let code = sqlite3_open_v2(url.path(percentEncoded: false), &handle, flags, nil)
        guard code == SQLITE_OK else {
            sqlite3_close_v2(handle)
            throw ImportError.unreadable(code: code)
        }
        sqlite3_busy_timeout(handle, 5_000)
    }

    deinit {
        for statement in idle.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    public func execute(_ sql: String, _ values: [SQLiteValue] = []) throws {
        try query(sql, values) { _ in }
    }

    public func query(_ sql: String, _ values: [SQLiteValue] = [], row: (SQLiteRow) throws -> Void) throws {
        let statement = try idle.removeValue(forKey: sql) ?? prepare(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            if let duplicate = idle.updateValue(statement, forKey: sql) { sqlite3_finalize(duplicate) }
        }
        for (index, value) in values.enumerated() {
            try check(bind(value, to: statement, at: Int32(index + 1)))
        }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw ImportError.unreadable(code: code) }
            try row(SQLiteRow(statement: statement))
        }
    }

    public func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Empty when there is no such table.
    public func columns(of table: String) throws -> Set<String> {
        var names: Set<String> = []
        try query("SELECT name FROM pragma_table_info(?)", [.text(table)]) { row in
            if let name = row.text(0) { names.insert(name) }
        }
        return names
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        guard let statement else { throw ImportError.unreadable(code: SQLITE_MISUSE) }
        return statement
    }

    private func bind(_ value: SQLiteValue, to statement: OpaquePointer, at index: Int32) -> Int32 {
        switch value {
        case .null: return sqlite3_bind_null(statement, index)
        case .integer(let number): return sqlite3_bind_int64(statement, index, number)
        case .real(let number): return sqlite3_bind_double(statement, index, number)
        case .text(let text):
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self) // SQLITE_TRANSIENT
            return sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), copy)
        }
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw ImportError.unreadable(code: code) }
    }
}
