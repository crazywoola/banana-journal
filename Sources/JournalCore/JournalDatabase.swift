import Foundation
import SQLite3
import Darwin

/// Disposable local index of the Markdown store. Call from one serial queue.
/// A portable archive contains the same records and topics without search caches.
public final class JournalDatabase {
    let db: OpaquePointer
    private var previous: [UUID: JournalEntry]?
    private var previousDataVersion: Int64?
    private static let applicationID = 0x424A4E4C // BJNL
    private static let version = 1
    private static let header = Data("SQLite format 3\0".utf8)
    private static let entriesSQL = """
        CREATE TABLE entries(
            id TEXT PRIMARY KEY NOT NULL, day TEXT NOT NULL, text TEXT NOT NULL,
            created_at REAL NOT NULL, modified_at REAL NOT NULL, mood TEXT,
            is_starred INTEGER NOT NULL CHECK(is_starred IN (0,1)), deleted_at REAL,
            source_id TEXT, source_hash TEXT, sync_history TEXT
        ) STRICT
        """
    private static let topicsSQL = """
        CREATE TABLE topics(
            entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
            topic TEXT NOT NULL, PRIMARY KEY(entry_id,topic)
        ) STRICT, WITHOUT ROWID
        """

    public convenience init(url: URL) throws {
        try Self.checkLocation(url)
        let created = try !JournalMarkdownFiles.exists(url)
        // Foundation normalizes /private/var back to the /var alias. Resolve
        // only the parent using realpath so SQLite can refuse linked leaves.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else { throw JournalError.invalid }
        defer { free(parent) }
        try self.init(path: String(cString: parent) + "/" + url.lastPathComponent)
        if created { try createSchema() }
        else {
            try verify()
            try JournalSearchIndex.repairIfIncomplete(db)
        }
    }

    private init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_PRIVATECACHE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            throw JournalError.invalid
        }
        db = handle
        sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
        try execute("PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY")
    }

    deinit { sqlite3_close_v2(db) }

    private static func checkLocation(_ url: URL) throws {
        guard url.isFileURL else { throw JournalError.invalid }
        try JournalMarkdownFiles.ensureDirectory(url.deletingLastPathComponent())
        for suffix in ["", "-journal", "-shm", "-wal"] {
            _ = try JournalMarkdownFiles.exists(URL(fileURLWithPath: url.path + suffix))
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw JournalError.invalid }
    }

    private func createSchema() throws {
        try execute("""
            BEGIN;
            PRAGMA application_id=\(Self.applicationID);
            PRAGMA user_version=\(Self.version);
            \(Self.entriesSQL);
            CREATE INDEX entries_day ON entries(day DESC, created_at DESC);
            \(Self.topicsSQL);
            CREATE INDEX topics_name ON topics(topic, entry_id);
            COMMIT;
            """)
    }

    private func verify() throws {
        for (pragma, value) in [("application_id", Self.applicationID), ("user_version", Self.version)] {
            let statement = try DatabaseStatement(db, "PRAGMA " + pragma)
            guard try statement.next(), sqlite3_column_int64(statement.raw, 0) == value else {
                throw JournalError.incompatible
            }
        }
        // Reject substituted views/virtual tables and unsupported table layouts.
        let schema = try DatabaseStatement(db, "SELECT name, sql FROM sqlite_schema WHERE name IN ('entries','topics')")
        var tables = [String: String]()
        while try schema.next() { tables[try schema.required(0)] = try schema.required(1) }
        guard tables == ["entries": Self.entriesSQL, "topics": Self.topicsSQL] else { throw JournalError.incompatible }
        for table in ["entries", "topics"] {
            let check = try DatabaseStatement(db, "PRAGMA quick_check('\(table)')")
            guard try check.next(), try check.required(0) == "ok" else { throw JournalError.invalid }
        }
    }

    public func update(_ entries: [JournalEntry], rebuild: Bool = false) throws {
        try apply(entries, rebuild: rebuild, search: true)
    }

    /// Build the replacement first. Failed rebuilds leave Markdown and the old file alone.
    public static func rebuild(at url: URL, entries: [JournalEntry]) throws -> JournalDatabase {
        try checkLocation(url)
        guard ["sqlite", "sqlite3", "db"].contains(url.pathExtension.lowercased()) else { throw JournalError.invalid }
        let bytes = try snapshot(entries, search: true)
        // This cache uses rollback journaling. Never attach an old sidecar to a new file.
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix)
            if try JournalMarkdownFiles.exists(sidecar) { try FileManager.default.removeItem(at: sidecar) }
        }
        try JournalMarkdownFiles.write(bytes, to: url)
        return try JournalDatabase(url: url)
    }

    public static func encode(_ entries: [JournalEntry], progress: JournalProgress? = nil) throws -> Data {
        try snapshot(entries, search: false, progress: progress)
    }

    private static func snapshot(_ entries: [JournalEntry], search: Bool, progress: JournalProgress? = nil) throws -> Data {
        let store = try JournalDatabase(path: ":memory:")
        try store.createSchema()
        try store.apply(entries, rebuild: false, search: search, progress: progress)
        var size: Int64 = 0
        guard let bytes = sqlite3_serialize(store.db, "main", &size, 0) else { throw JournalError.invalid }
        defer { sqlite3_free(bytes) }
        return Data(bytes: bytes, count: Int(size))
    }

    public static func decode(_ data: Data) throws -> [JournalEntry] {
        guard data.starts(with: header) else { return try JournalDisk.decode(data) }
        guard data.count >= 100 else { throw JournalError.invalid }
        let store = try JournalDatabase(path: ":memory:")
        guard let memory = sqlite3_malloc64(UInt64(data.count)) else { throw JournalError.invalid }
        let bytes = memory.assumingMemoryBound(to: UInt8.self)
        data.copyBytes(to: bytes, count: data.count)
        let size = Int64(data.count)
        // SQLite owns and releases this buffer, even when deserialization fails.
        let flags = UInt32(SQLITE_DESERIALIZE_READONLY | SQLITE_DESERIALIZE_FREEONCLOSE)
        guard sqlite3_deserialize(store.db, "main", bytes, size, size, flags) == SQLITE_OK else {
            throw JournalError.invalid
        }
        try store.execute("PRAGMA query_only=ON; PRAGMA trusted_schema=OFF")
        try store.verify()
        return try store.readEntries()
    }

    private func apply(_ entries: [JournalEntry], rebuild: Bool, search: Bool, progress: JournalProgress? = nil) throws {
        try JournalDisk.validate(entries)
        let current = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        try execute("BEGIN IMMEDIATE")
        do {
            if search { try JournalSearchIndex.prepare(db) }
            if rebuild {
                if search { try JournalSearchIndex.reset(db) }
                try execute("DELETE FROM topics; DELETE FROM entries")
            }
            // Another connection may have committed since our last update.
            // Consult data_version under the writer lock before reusing the cache.
            let version = try DatabaseStatement(db, "PRAGMA data_version")
            guard try version.next() else { throw JournalError.invalid }
            let currentVersion = sqlite3_column_int64(version.raw, 0)
            let cached = previousDataVersion == currentVersion ? previous : nil
            let old = try rebuild ? [:] : cached ?? Dictionary(uniqueKeysWithValues: readEntries().map { ($0.id, $0) })
            let remove = try DatabaseStatement(db, "DELETE FROM entries WHERE id=?")
            for id in old.keys where current[id] == nil {
                if search { try JournalSearchIndex.remove(db, id: id) }
                try remove.run([id.uuidString])
            }
            // Keep row IDs and topic rows stable for metadata-only changes.
            let write = try DatabaseStatement(db, """
                INSERT INTO entries VALUES (?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET day=excluded.day, text=excluded.text,
                    created_at=excluded.created_at, modified_at=excluded.modified_at,
                    mood=excluded.mood, is_starred=excluded.is_starred, deleted_at=excluded.deleted_at,
                    source_id=excluded.source_id, source_hash=excluded.source_hash, sync_history=excluded.sync_history
                """)
            let clearTopics = try DatabaseStatement(db, "DELETE FROM topics WHERE entry_id=?")
            let topic = try DatabaseStatement(db, "INSERT INTO topics(entry_id,topic) VALUES(?,?)")
            let reporter = JournalProgressReporter(total: entries.count, progress: progress)
            for (index, entry) in entries.enumerated() {
                let prior = old[entry.id]
                let textChanged = prior?.text.utf8.elementsEqual(entry.text.utf8) != true
                guard prior != entry || textChanged else { continue }
                try write.run(entry)
                if textChanged || (prior?.deletedAt == nil) != (entry.deletedAt == nil) {
                    if prior != nil { try clearTopics.run([entry.id.uuidString]) }
                    if entry.deletedAt == nil {
                        for name in entry.linkedTopics { try topic.run([entry.id.uuidString, name]) }
                    }
                }
                // FTS also serves explicit searches in the recycle bin.
                if search && textChanged { try JournalSearchIndex.upsert(db, entry: entry) }
                reporter.completed(index + 1)
            }
            try execute("COMMIT")
            previous = current
            previousDataVersion = currentVersion
            reporter.finish()
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func readEntries() throws -> [JournalEntry] {
        let query = try DatabaseStatement(db, "SELECT * FROM entries ORDER BY rowid")
        var entries = [JournalEntry]()
        while try query.next() { entries.append(try query.entry()) }
        try JournalDisk.validate(entries)
        return entries
    }
}
