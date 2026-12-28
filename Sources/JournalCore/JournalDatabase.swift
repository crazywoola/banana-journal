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
    private static let mediaVersion = 2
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
    // Keep the v1 entries layout and its FTS index intact. This extension
    // stores just ordered references. No image, movie or thumbnail bytes.
    private static let mediaSQL = """
        CREATE TABLE media(
            entry_id TEXT PRIMARY KEY NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
            files TEXT NOT NULL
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

    private init(path: String, readOnly: Bool = false) throws {
        var handle: OpaquePointer?
        let mode = readOnly ? SQLITE_OPEN_READONLY | SQLITE_OPEN_URI : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let flags = mode | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_PRIVATECACHE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            throw JournalError.invalid
        }
        db = handle
        sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
        if readOnly { try execute("PRAGMA query_only=ON") }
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

    private func pragma(_ name: String) throws -> Int64 {
        let statement = try DatabaseStatement(db, "PRAGMA " + name)
        guard try statement.next() else { throw JournalError.invalid }
        return sqlite3_column_int64(statement.raw, 0)
    }

    private func verify() throws {
        let version = try pragma("user_version")
        guard try pragma("application_id") == Self.applicationID,
              version == Self.version || version == Self.mediaVersion else { throw JournalError.incompatible }
        // Reject substituted views/virtual tables and unsupported table layouts.
        let schema = try DatabaseStatement(db, "SELECT name, sql FROM sqlite_schema WHERE name IN ('entries','topics','media')")
        var tables = [String: String]()
        while try schema.next() { tables[try schema.required(0)] = try schema.required(1) }
        var expected = ["entries": Self.entriesSQL, "topics": Self.topicsSQL]
        if version == Self.mediaVersion { expected["media"] = Self.mediaSQL }
        guard tables == expected else { throw JournalError.incompatible }
        for table in expected.keys {
            let check = try DatabaseStatement(db, "PRAGMA quick_check('\(table)')")
            guard try check.next(), try check.required(0) == "ok" else { throw JournalError.invalid }
        }
        if version == Self.mediaVersion {
            let orphans = try DatabaseStatement(db, "PRAGMA foreign_key_check(media)")
            guard try !orphans.next() else { throw JournalError.invalid }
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

    /// Stream an export straight to a new SQLite file. Publish via an exclusive
    /// rename after closing SQLite so a cancelled export never replaces a backup.
    public static func writeSnapshot(_ entries: [JournalEntry], to url: URL,
                                     progress: JournalProgress? = nil) throws {
        let path = try snapshotPath(url)
        guard try !JournalMarkdownFiles.exists(url) else { throw JournalMarkdownError.changed }
        let stage = url.deletingLastPathComponent().appendingPathComponent(".\(UUID()).sqlite")
        let scratch = try snapshotPath(stage)
        let fd = open(scratch, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        close(fd)
        defer { unlink(scratch) }
        do {
            let store = try JournalDatabase(path: scratch)
            try store.createSchema()
            try store.apply(entries, rebuild: false, search: false) { count, total in
                if count < total { progress?(count, total) }
            }
        }
        try Task.checkCancellation()
        guard renamex_np(scratch, path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        progress?(entries.count, entries.count)
    }

    /// Read a self-contained, immutable snapshot without opening or creating
    /// sidecars in the source folder. A live WAL database is not an export.
    public static func readSnapshot(at url: URL) throws -> [JournalEntry] {
        let path = try snapshotPath(url)
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw JournalMarkdownError.unsafePath }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_nlink == 1, before.st_size >= 100 else { throw JournalError.invalid }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/-_.~"))
        guard let escaped = path.addingPercentEncoding(withAllowedCharacters: safe) else { throw JournalError.invalid }
        let store = try JournalDatabase(path: "file:\(escaped)?immutable=1", readOnly: true)
        try store.verify()
        let entries = try store.readEntries()
        var after = stat()
        guard lstat(path, &after) == 0, before.st_ino == after.st_ino, before.st_dev == after.st_dev,
              before.st_size == after.st_size, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw JournalMarkdownError.changed }
        return entries
    }

    private static func snapshotPath(_ url: URL) throws -> String {
        guard url.isFileURL, url.host?.isEmpty != false, !url.pathComponents.contains(".."),
              !url.path.contains("\0"), !url.lastPathComponent.isEmpty else { throw JournalMarkdownError.unsafePath }
        for suffix in ["-journal", "-shm", "-wal"] {
            if try JournalMarkdownFiles.exists(URL(fileURLWithPath: url.path + suffix)) {
                throw JournalError.invalid
            }
        }
        let path = url.path
        return path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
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
            let currentVersion = try pragma("data_version")
            let cached = previousDataVersion == currentVersion ? previous : nil
            let old = try rebuild ? [:] : cached ?? Dictionary(uniqueKeysWithValues: readEntries().map { ($0.id, $0) })
            var hasMedia = try pragma("user_version") == Self.mediaVersion
            if !hasMedia && entries.contains(where: { !$0.media.isEmpty }) {
                try execute("\(Self.mediaSQL); PRAGMA user_version=\(Self.mediaVersion)")
                hasMedia = true
            }
            let writeMedia = try hasMedia ? DatabaseStatement(db, "INSERT OR REPLACE INTO media VALUES(?,?)") : nil
            let clearMedia = try hasMedia ? DatabaseStatement(db, "DELETE FROM media WHERE entry_id=?") : nil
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
                if index.isMultiple(of: 128) { try Task.checkCancellation() }
                let prior = old[entry.id]
                let textChanged = prior?.text.utf8.elementsEqual(entry.text.utf8) != true
                guard prior != entry || textChanged else { continue }
                try write.run(entry)
                if hasMedia && (prior?.media ?? []) != entry.media {
                    if entry.media.isEmpty {
                        try clearMedia?.run([entry.id.uuidString])
                    } else {
                        let files = try JSONEncoder().encode(entry.media)
                        try writeMedia?.run([entry.id.uuidString, String(decoding: files, as: UTF8.self)])
                    }
                }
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
        let media = try pragma("user_version") == Self.mediaVersion
        let query = try DatabaseStatement(db, media
            ? "SELECT e.*, m.files FROM entries e LEFT JOIN media m ON m.entry_id=e.id ORDER BY e.rowid"
            : "SELECT * FROM entries ORDER BY rowid")
        var entries = [JournalEntry]()
        while try query.next() { entries.append(try query.entry()) }
        try JournalDisk.validate(entries)
        return entries
    }
}
