import Foundation
import SQLite3

public enum SQLiteValue {
    case text(String)
    case integer(Int64)
    case real(Double)
    case blob(Data)
    case null

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .integer(let i): return String(i)
        case .real(let r): return String(r)
        case .blob, .null: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .integer(let i): return Int(i)
        case .real(let r): return Int(r)
        case .text(let s): return Int(s)
        case .blob, .null: return nil
        }
    }

    public var int64Value: Int64? {
        switch self {
        case .integer(let i): return i
        case .real(let r): return Int64(r)
        case .text(let s): return Int64(s)
        case .blob, .null: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .real(let r): return r
        case .integer(let i): return Double(i)
        case .text(let s): return Double(s)
        case .blob, .null: return nil
        }
    }
}

public struct SQLiteRow {
    public let columns: [String: SQLiteValue]

    public func string(_ name: String) -> String? {
        columns[name]?.stringValue
    }

    public func int(_ name: String) -> Int? {
        columns[name]?.intValue
    }

    public func int64(_ name: String) -> Int64? {
        columns[name]?.int64Value
    }

    public func double(_ name: String) -> Double? {
        columns[name]?.doubleValue
    }
}

/// Captures size and modification timestamp of a SQLite database and its -wal/-shm sidecars
/// so monitors can skip opening and querying unchanged databases.
public struct SQLiteFileFingerprint: Equatable {
    public struct FileStamp: Equatable {
        public let size: UInt64
        public let modifiedAt: Date?
    }

    public let db: FileStamp?
    public let wal: FileStamp?
    public let shm: FileStamp?

    public init(databasePath: String) {
        self.db = Self.stamp(for: databasePath)
        self.wal = Self.stamp(for: databasePath + "-wal")
        self.shm = Self.stamp(for: databasePath + "-shm")
    }

    private static func stamp(for path: String) -> FileStamp? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let modifiedAt = attrs[.modificationDate] as? Date
        return FileStamp(size: size, modifiedAt: modifiedAt)
    }
}

/// Strictly read-only SQLite wrapper using SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX.
/// Never creates files or writes to databases.
public final class SQLiteReadOnlyDatabase {
    private var db: OpaquePointer?
    private let path: String

    public init?(path: String, busyTimeoutMs: Int32 = 400) {
        guard FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        self.path = path
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            if let handle {
                sqlite3_close_v2(handle)
            }
            return nil
        }
        sqlite3_busy_timeout(opened, busyTimeoutMs)
        self.db = opened
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    public func query(_ sql: String) -> [SQLiteRow] {
        tryQuery(sql) ?? []
    }

    /// Returns nil when SQLite hits SQLITE_BUSY / SQLITE_LOCKED / error after 1 brief retry,
    /// allowing callers to distinguish transient WAL checkpoint locks from empty tables.
    public func tryQuery(_ sql: String) -> [SQLiteRow]? {
        if let db, let rows = executeQueryOnce(sql, on: db) {
            return rows
        }
        if !FileManager.default.fileExists(atPath: path + "-wal"),
           let rows = queryImmutableReadOnly(sql) {
            return rows
        }
        usleep(60_000)
        if let db, let rows = executeQueryOnce(sql, on: db) {
            return rows
        }
        if !FileManager.default.fileExists(atPath: path + "-wal") {
            return queryImmutableReadOnly(sql)
        }
        return nil
    }

    private func queryImmutableReadOnly(_ sql: String) -> [SQLiteRow]? {
        let uri = URL(fileURLWithPath: path).absoluteString + "?immutable=1"
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            if let handle {
                sqlite3_close_v2(handle)
            }
            return nil
        }
        defer { sqlite3_close_v2(opened) }
        return executeQueryOnce(sql, on: opened)
    }

    private func executeQueryOnce(_ sql: String, on handle: OpaquePointer) -> [SQLiteRow]? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            return nil
        }
        defer { sqlite3_finalize(statement) }

        let columnCount = sqlite3_column_count(statement)
        var columnNames: [String] = []
        columnNames.reserveCapacity(Int(columnCount))
        for idx in 0..<columnCount {
            if let cName = sqlite3_column_name(statement, idx) {
                columnNames.append(String(cString: cName))
            } else {
                columnNames.append("col_\(idx)")
            }
        }

        var rows: [SQLiteRow] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                dict.reserveCapacity(Int(columnCount))
                for idx in 0..<columnCount {
                    let name = columnNames[Int(idx)]
                    switch sqlite3_column_type(statement, idx) {
                    case SQLITE_TEXT:
                        if let textPtr = sqlite3_column_text(statement, idx) {
                            dict[name] = .text(String(cString: textPtr))
                        } else {
                            dict[name] = .null
                        }
                    case SQLITE_INTEGER:
                        dict[name] = .integer(sqlite3_column_int64(statement, idx))
                    case SQLITE_FLOAT:
                        dict[name] = .real(sqlite3_column_double(statement, idx))
                    case SQLITE_BLOB:
                        let length = Int(sqlite3_column_bytes(statement, idx))
                        if length > 0, let bytes = sqlite3_column_blob(statement, idx) {
                            dict[name] = .blob(Data(bytes: bytes, count: length))
                        } else {
                            dict[name] = .blob(Data())
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(SQLiteRow(columns: dict))
            } else if stepResult == SQLITE_DONE {
                return rows
            } else {
                return nil
            }
        }
    }
}
