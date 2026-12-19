// GSEC (LORA-PHASE2): a small wrapper over the system SQLite3 (no new package; the same pattern as
// GsecTools MessageSearchIndex). Used on one thread (the main actor) only.
import Foundation
import SQLite3

public enum LoRaSQLValue: Equatable, Sendable {
    case null
    case int(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public struct LoRaDatabaseError: Error, CustomStringConvertible, Sendable {
    public var code: Int32
    public var message: String
    public var description: String { "SQLite \(code): \(message)" }
}

/// One result row, by column name.
public struct LoRaRow: Sendable {
    let values: [String: LoRaSQLValue]

    public subscript(_ column: String) -> LoRaSQLValue { values[column] ?? .null }

    public func int(_ column: String) -> Int64? {
        switch self[column] {
        case .int(let value): value
        case .real(let value): Int64(value)
        case .text(let value): Int64(value)
        default: nil
        }
    }

    public func real(_ column: String) -> Double? {
        switch self[column] {
        case .real(let value): value
        case .int(let value): Double(value)
        default: nil
        }
    }

    public func text(_ column: String) -> String? {
        switch self[column] {
        case .text(let value): value
        case .int(let value): String(value)
        default: nil
        }
    }

    public func blob(_ column: String) -> Data? {
        switch self[column] {
        case .blob(let value): value
        default: nil
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class LoRaDatabase {
    private var handle: OpaquePointer?

    /// Opens (creates) the database at `url`; nil = in memory (tests).
    public init(url: URL?) throws {
        let path = url?.path ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            handle = nil
            throw LoRaDatabaseError(code: result, message: message)
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit {
        sqlite3_close(handle)
    }

    public func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &error)
        if result != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(error)
            throw LoRaDatabaseError(code: result, message: message)
        }
    }

    /// Runs a statement; returns the number of changed rows.
    @discardableResult
    public func run(_ sql: String, _ arguments: [LoRaSQLValue] = []) throws -> Int {
        let statement = try prepare(sql, arguments)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw error(result) }
        return Int(sqlite3_changes(handle))
    }

    public func query(_ sql: String, _ arguments: [LoRaSQLValue] = []) throws -> [LoRaRow] {
        let statement = try prepare(sql, arguments)
        defer { sqlite3_finalize(statement) }
        var rows: [LoRaRow] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw error(result) }
            var values: [String: LoRaSQLValue] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, index))
                switch sqlite3_column_type(statement, index) {
                case SQLITE_INTEGER:
                    values[name] = .int(sqlite3_column_int64(statement, index))
                case SQLITE_FLOAT:
                    values[name] = .real(sqlite3_column_double(statement, index))
                case SQLITE_TEXT:
                    values[name] = .text(String(cString: sqlite3_column_text(statement, index)))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, index))
                    if count > 0, let bytes = sqlite3_column_blob(statement, index) {
                        values[name] = .blob(Data(bytes: bytes, count: count))
                    } else {
                        values[name] = .blob(Data())
                    }
                default:
                    values[name] = .null
                }
            }
            rows.append(LoRaRow(values: values))
        }
        return rows
    }

    public var userVersion: Int {
        (try? query("PRAGMA user_version").first?.int("user_version")).flatMap { $0 }.map(Int.init) ?? 0
    }

    /// BEGIN IMMEDIATE … COMMIT; ROLLBACK when `body` throws.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: Private

    private func prepare(_ sql: String, _ arguments: [LoRaSQLValue]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK else { throw error(result) }
        for (offset, argument) in arguments.enumerated() {
            let index = Int32(offset + 1)
            switch argument {
            case .null: sqlite3_bind_null(statement, index)
            case .int(let value): sqlite3_bind_int64(statement, index, value)
            case .real(let value): sqlite3_bind_double(statement, index, value)
            case .text(let value): sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
            case .blob(let value):
                _ = value.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), sqliteTransient)
                }
            }
        }
        return statement
    }

    private func error(_ code: Int32) -> LoRaDatabaseError {
        LoRaDatabaseError(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "")
    }
}

extension LoRaSQLValue {
    static func optional(_ value: Int64?) -> LoRaSQLValue { value.map { .int($0) } ?? .null }
    static func optional(_ value: Int?) -> LoRaSQLValue { value.map { .int(Int64($0)) } ?? .null }
    static func optional(_ value: Double?) -> LoRaSQLValue { value.map { .real($0) } ?? .null }
    static func optional(_ value: String?) -> LoRaSQLValue { value.map { .text($0) } ?? .null }
    static func optional(_ value: Data?) -> LoRaSQLValue { value.map { .blob($0) } ?? .null }
    static func bool(_ value: Bool) -> LoRaSQLValue { .int(value ? 1 : 0) }
}
