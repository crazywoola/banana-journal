import Foundation
import SQLite3

/// Bind the UTF-8 byte count explicitly so even an embedded NUL survives a round trip.
final class DatabaseStatement {
    let raw: OpaquePointer

    init(_ db: OpaquePointer, _ sql: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw JournalError.invalid
        }
        raw = statement
    }

    deinit { sqlite3_finalize(raw) }

    func next() throws -> Bool {
        switch sqlite3_step(raw) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw JournalError.invalid
        }
    }

    func bind(_ value: String?, _ column: Int32) throws {
        guard let value else { return }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard let count = Int32(exactly: value.utf8.count),
              sqlite3_bind_text(raw, column, value, count, transient) == SQLITE_OK else { throw JournalError.invalid }
    }

    private func bindDate(_ value: Date?, _ column: Int32) throws {
        guard let value else { return }
        let seconds = value.timeIntervalSinceReferenceDate
        guard seconds.isFinite, sqlite3_bind_double(raw, column, seconds) == SQLITE_OK else { throw JournalError.invalid }
    }

    private func finish() throws {
        guard sqlite3_step(raw) == SQLITE_DONE, sqlite3_reset(raw) == SQLITE_OK,
              sqlite3_clear_bindings(raw) == SQLITE_OK else { throw JournalError.invalid }
    }

    func run(_ strings: [String]) throws {
        for (index, value) in strings.enumerated() { try bind(value, Int32(index + 1)) }
        try finish()
    }

    func run(_ entry: JournalEntry) throws {
        try bind(entry.id.uuidString, 1)
        try bind(entry.day, 2)
        try bind(entry.text, 3)
        try bindDate(entry.createdAt, 4)
        try bindDate(entry.modifiedAt, 5)
        try bind(entry.mood, 6)
        guard sqlite3_bind_int(raw, 7, entry.isStarred ? 1 : 0) == SQLITE_OK else { throw JournalError.invalid }
        try bindDate(entry.deletedAt, 8)
        try bind(entry.sourceID, 9)
        try bind(entry.sourceHash, 10)
        if let history = entry.syncHistory {
            try bind(String(decoding: JSONEncoder().encode(history), as: UTF8.self), 11)
        }
        try finish()
    }

    private func optional(_ column: Int32) throws -> String? {
        if sqlite3_column_type(raw, column) == SQLITE_NULL { return nil }
        return try required(column)
    }

    func required(_ column: Int32) throws -> String {
        guard sqlite3_column_type(raw, column) == SQLITE_TEXT, let bytes = sqlite3_column_text(raw, column),
              let value = String(bytes: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(raw, column))),
                                 encoding: .utf8) else { throw JournalError.invalid }
        return value
    }

    private func date(_ column: Int32) throws -> Date {
        let seconds = sqlite3_column_double(raw, column)
        guard sqlite3_column_type(raw, column) == SQLITE_FLOAT, seconds.isFinite else { throw JournalError.invalid }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    func entry() throws -> JournalEntry {
        let star = sqlite3_column_int64(raw, 6)
        guard let id = UUID(uuidString: try required(0)), star == 0 || star == 1 else { throw JournalError.invalid }
        var value = try JournalEntry(id: id, day: required(1), createdAt: date(3), modifiedAt: date(4),
                                     text: required(2), mood: optional(5), isStarred: star == 1,
                                     deletedAt: sqlite3_column_type(raw, 7) == SQLITE_NULL ? nil : date(7),
                                     sourceID: optional(8), sourceHash: optional(9))
        if let history = try optional(10) {
            value.syncHistory = try JSONDecoder().decode([String].self, from: Data(history.utf8))
        }
        if sqlite3_column_count(raw) == 12, let files = try optional(11) {
            value.media = try JSONDecoder().decode([JournalMedia].self, from: Data(files.utf8))
        }
        return value
    }
}
