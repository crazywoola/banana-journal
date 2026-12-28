import Foundation

/// One session is shared by copies of JournalDisk. Its last successful read is
/// the baseline for detecting writes from other editors. All mutation is locked.
final class JournalMarkdownStore: @unchecked Sendable {
    private typealias Files = JournalMarkdownFiles
    private static let lock = NSLock()
    private let files: Files
    private var baseline: Snapshot?

    init(directory: URL, markdownDirectory: URL) {
        files = Files(directory: directory, markdownDirectory: markdownDirectory)
    }

    private struct Snapshot {
        var entries: [JournalEntry]
        var indexHash: String?
        var pageHashes: [String: String]
        var textHashes: [UUID: String]
    }

    /// Live prose exists only in Markdown. Recycle bin contents stay private.
    private struct Record: Codable {
        var entry: JournalEntry
        let textHash: String?

        init(_ value: JournalEntry, textHash: String?) {
            entry = value
            self.textHash = textHash
            if value.deletedAt == nil { entry.text = "" }
        }
    }

    private struct Index: Codable {
        let version: Int
        let records: [Record]
    }

    func load() throws -> [JournalEntry] {
        try Self.lock.withLock {
            try prepare()
            let snapshot = try read()
            baseline = snapshot
            return snapshot.entries
        }
    }

    func save(_ entries: [JournalEntry], progress: JournalProgress? = nil) throws {
        try JournalDisk.validate(entries)
        try Self.lock.withLock {
            try prepare()
            let initial = try baseline ?? read(forSave: true)
            // Removal is represented by a tombstone, not an omitted ID. A stale
            // save must not silently remove newly discovered Markdown entries.
            guard Set(initial.entries.map(\.id)).isSubset(of: Set(entries.map(\.id))) else {
                throw JournalMarkdownError.changed
            }
            baseline = try persist(entries, from: initial, progress: progress)
        }
    }

    func resetWorkspace() throws {
        try Self.lock.withLock {
            defer { baseline = nil }
            try WorkspaceReset.run(files)
        }
    }

    func withDraftAccess<T>(discarding original: JournalMedia? = nil, _ work: () throws -> T) throws -> T {
        try Self.lock.withLock {
            try prepareWorkspace()
            // Another writer may have just committed a note or restored an
            // index referencing the original. Do not trust a stale session.
            if let original {
                guard let baseline, try Files.read(files.index).map(Files.digest) == baseline.indexHash,
                      !baseline.entries.contains(where: { $0.media.contains(original) })
                else { throw JournalMarkdownError.changed }
            }
            return try work()
        }
    }

    private func prepareWorkspace() throws {
        if try WorkspaceReset.recover(files) { baseline = nil }
        try Files.ensureDirectory(files.directory)
    }

    private func prepare() throws {
        try prepareWorkspace()
        try Files.ensureDirectory(files.markdownDirectory)
        try files.recover()
    }

    private func read(forSave: Bool = false) throws -> Snapshot {
        let bytes = try Files.read(files.index)
        let index = try bytes.map { try JSONDecoder().decode(Index.self, from: $0) }
        guard index == nil || index?.version == 1 else { throw JournalError.incompatible }
        let records = index?.records ?? []
        try JournalDisk.validate(records.map(\.entry))
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.entry.id, $0) })
        let expected = Dictionary(grouping: records.filter { $0.entry.deletedAt == nil }, by: { $0.entry.day })
        var live = [UUID: JournalEntry]()
        var added = [JournalEntry]()
        var hashes = [String: String]()
        var textHashes = [UUID: String]()
        var changed = false
        let names = try FileManager.default.contentsOfDirectory(atPath: files.markdownDirectory.path)
        for name in names.sorted() where name.hasSuffix(".md") {
            let day = String(name.dropLast(3))
            guard let noon = CalendarDay.date(day) else { continue }
            guard let data = try Files.read(files.page(day)) else { throw JournalMarkdownError.changed }
            hashes[day] = Files.digest(data)
            let blocks = try JournalMarkdownCodec.decode(data)
            let marked = Set(blocks.compactMap(\.id))
            let missing = (expected[day] ?? []).filter { !marked.contains($0.entry.id) }
            for (offset, block) in blocks.enumerated() {
                let id = block.id ?? (missing.count == 1 ? missing[0].entry.id : UUID())
                guard live[id] == nil else { throw JournalError.invalid }
                let hash = Files.digest(Data(block.text.utf8))
                textHashes[id] = hash
                if let record = byID[id] {
                    var value = record.entry
                    guard value.deletedAt == nil, value.day == day else { throw JournalError.invalid }
                    if !value.media.isEmpty && block.damagedFooter {
                        throw JournalMarkdownError.mediaFooter(day)
                    }
                    value.text = block.text
                    if record.textHash != hash || value.media != block.media {
                        value.media = block.media
                        value.modifiedAt = Date()
                        changed = true
                    }
                    live[id] = value
                } else {
                    let value = JournalEntry(id: id, day: day, createdAt: noon.addingTimeInterval(-Double(offset)),
                                             text: block.text, media: block.media)
                    live[id] = value
                    added.append(value)
                }
            }
        }
        let restored = try records.map { record -> JournalEntry in
            let item = record.entry
            if item.deletedAt != nil { return item }
            guard let value = live[item.id] else { throw JournalMarkdownError.missing(item.day) }
            return value
        }
        let snapshot = Snapshot(entries: restored + added, indexHash: bytes.map(Files.digest),
                                pageHashes: hashes, textHashes: textHashes)
        if forSave && (changed || !added.isEmpty) {
            // A fresh disk object has never handed these external changes to
            // the caller. Reading them as a side effect of save is insufficient.
            throw JournalMarkdownError.changed
        }

        if index == nil, let old = try Files.read(files.legacy) {
            // Keep the old file as a read-only migration backup. Once the index
            // has committed it must never be replayed, even if every note is deleted.
            let legacy = try JournalDisk.decode(old)
            let previous = Dictionary(uniqueKeysWithValues: legacy.map { ($0.id, $0) })
            for item in added {
                if let original = previous[item.id],
                   original.text != item.text || original.media != item.media
                    || original.day != item.day || original.deletedAt != nil {
                    throw JournalMarkdownError.changed
                }
            }
            return try persist(legacy + added.filter { previous[$0.id] == nil }, from: snapshot)
        }
        if changed || !added.isEmpty {
            // Re-index external edits without reformatting the user's Markdown.
            return try persist(snapshot.entries, from: snapshot)
        }
        return snapshot
    }

    private func persist(_ entries: [JournalEntry], from initial: Snapshot,
                         progress: JournalProgress? = nil) throws -> Snapshot {
        let old = Dictionary(grouping: initial.entries.lazy.filter { $0.deletedAt == nil }, by: \.day)
        let new = Dictionary(grouping: entries.lazy.filter { $0.deletedAt == nil }, by: \.day)
        var hashes = initial.pageHashes
        var textHashes = initial.textHashes
        var changes = [Files.Change]()
        for day in Set(old.keys).union(new.keys).sorted() {
            let before = (old[day] ?? []).sorted(by: JournalEntry.newestFirst)
            let after = (new[day] ?? []).sorted(by: JournalEntry.newestFirst)
            if before.elementsEqual(after, by: {
                $0.id == $1.id && $0.media == $1.media && $0.text.utf8.elementsEqual($1.text.utf8)
            }) {
                continue
            }
            // Reuse text digests for byte-identical days. A star or mood change
            // should not allocate and hash a second copy of every journal body.
            for entry in before { textHashes.removeValue(forKey: entry.id) }
            let data = after.isEmpty ? nil : JournalMarkdownCodec.encode(after)
            changes.append(Files.Change(day: day, expected: hashes[day], data: data))
            hashes[day] = data.map(Files.digest)
        }
        let records = entries.map { entry in
            if entry.deletedAt == nil, textHashes[entry.id] == nil {
                textHashes[entry.id] = Files.digest(Data(entry.text.utf8))
            }
            return Record(entry, textHash: textHashes[entry.id])
        }
        let index = Index(version: 1, records: records)
        let bytes = try JSONEncoder().encode(index)
        try files.apply(changes, newIndex: bytes, replacing: initial.indexHash, progress: progress)
        return Snapshot(entries: entries, indexHash: Files.digest(bytes), pageHashes: hashes,
                        textHashes: textHashes)
    }
}
