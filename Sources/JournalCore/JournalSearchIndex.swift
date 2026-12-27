import Foundation
import SQLite3

/// Disposable tables created only in the local cache. The caller groups index writes
/// and the corresponding journal changes in one transaction.
enum JournalSearchIndex {
    static func prepare(_ db: OpaquePointer) throws {
        guard try !hasIndex(db) else { return }
        try build(db)
    }

    /// Only check coverage when opening a cache, never on each keystroke.
    /// Existing table names alone do not prove all notes were indexed.
    static func repairIfIncomplete(_ db: OpaquePointer) throws {
        guard try hasIndex(db) else { return }
        let coverage = try DatabaseStatement(db, """
            SELECT (SELECT count(*) FROM entries) = (SELECT count(*) FROM search_ids)
                AND NOT EXISTS (
                    SELECT 1 FROM entries e
                    LEFT JOIN search_ids s ON s.id=e.id
                    LEFT JOIN search_grams g ON g.rowid=s.seq
                    WHERE g.rowid IS NULL
                )
            """)
        guard try coverage.next() else { throw JournalError.invalid }
        let complete = sqlite3_column_int(coverage.raw, 0) == 1
        _ = try coverage.next()
        if !complete { try build(db) }
    }

    private static func build(_ db: OpaquePointer) throws {
        // A search can precede the first update. Keep initialization atomic in that
        // case, too, so a failed backfill cannot leave a partially populated index.
        try DatabaseStatement(db, "SAVEPOINT create_search").run([])
        do {
            try populate(db)
            try DatabaseStatement(db, "RELEASE create_search").run([])
        } catch {
            try? DatabaseStatement(db, "ROLLBACK TO create_search").run([])
            try? DatabaseStatement(db, "RELEASE create_search").run([])
            throw error
        }
    }

    private static func hasIndex(_ db: OpaquePointer) throws -> Bool {
        let check = try DatabaseStatement(db, """
            SELECT count(*) FROM sqlite_master
            WHERE type = 'table' AND name IN ('search_ids', 'search_grams')
            """)
        return try check.next() && sqlite3_column_int(check.raw, 0) == 2
    }

    private static func populate(_ db: OpaquePointer) throws {
        try DatabaseStatement(db, "DROP TABLE IF EXISTS search_grams").run([])
        try DatabaseStatement(db, "DROP TABLE IF EXISTS search_ids").run([])
        try DatabaseStatement(db, "CREATE TABLE search_ids(seq INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE)").run([])
        try DatabaseStatement(db, """
            CREATE VIRTUAL TABLE search_grams USING fts5(body, tokenize='trigram case_sensitive 1', columnsize=0)
            """).run([])
        let existing = try DatabaseStatement(db, "SELECT id, text FROM entries")
        while try existing.next() { try put(db, id: existing.required(0), text: existing.required(1)) }
    }

    static func upsert(_ db: OpaquePointer, entry: JournalEntry) throws {
        try put(db, id: entry.id.uuidString, text: entry.text)
    }

    private static func put(_ db: OpaquePointer, id: String, text: String) throws {
        try DatabaseStatement(db, "INSERT OR IGNORE INTO search_ids(id) VALUES (?)").run([id])
        try DatabaseStatement(db, """
            INSERT OR REPLACE INTO search_grams(rowid,body) SELECT seq,? FROM search_ids WHERE id=?
            """).run([padded(text), id])
    }

    static func remove(_ db: OpaquePointer, id: UUID) throws {
        try DatabaseStatement(db, """
            DELETE FROM search_grams WHERE rowid=(SELECT seq FROM search_ids WHERE id=?)
            """).run([id.uuidString])
        try DatabaseStatement(db, "DELETE FROM search_ids WHERE id=?").run([id.uuidString])
    }

    static func reset(_ db: OpaquePointer) throws {
        try DatabaseStatement(db, "DELETE FROM search_grams").run([])
        try DatabaseStatement(db, "DELETE FROM search_ids").run([])
    }

    /// Separate each scalar with a sentinel. Even one Chinese character is a complete
    /// trigram, so short queries use the same inverted index as multi-word phrases.
    private static func padded(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
        var bytes = [UInt8]()
        bytes.reserveCapacity(folded.utf8.count * 2 + 1)
        for byte in folded.utf8 {
            if byte & 0xc0 != 0x80 { bytes.append(31) }
            bytes.append(byte == 0 ? 32 : byte)
        }
        bytes.append(31)
        return String(decoding: bytes, as: UTF8.self)
    }

    static func search(_ db: OpaquePointer, term: String) throws -> Set<UUID> {
        try prepare(db)
        let terms = term.split(whereSeparator: \.isWhitespace)
        let query: DatabaseStatement
        if terms.isEmpty {
            query = try DatabaseStatement(db, "SELECT id FROM search_ids")
        } else {
            // Quote each literal for FTS separately. SQL binding alone does not escape
            // FTS operators, quotes or column filters.
            let phrases = terms.map { word in
                let escaped = padded(String(word)).replacingOccurrences(of: "\"", with: "\"\"")
                return "\"" + escaped + "\""
            }
            query = try DatabaseStatement(db, """
                SELECT id FROM search_ids JOIN search_grams ON search_grams.rowid=search_ids.seq
                WHERE search_grams MATCH ?
                """)
            try query.bind(phrases.joined(separator: " AND "), 1)
        }
        var result = Set<UUID>()
        while try query.next() {
            guard let id = UUID(uuidString: try query.required(0)) else { throw JournalError.invalid }
            result.insert(id)
        }
        return result
    }
}

public extension JournalDatabase {
    /// Matches each whitespace-separated term literally anywhere in the note.
    /// Includes soft-deleted entries so that callers can also search the trash.
    func search(_ term: String) throws -> Set<UUID> {
        try JournalSearchIndex.search(db, term: term)
    }
}
