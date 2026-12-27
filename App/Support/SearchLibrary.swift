import Foundation
import JournalCore

/// Keep SQLite and expensive indexing off the editing thread. A late request
/// cannot install stale results after a newer Markdown revision has arrived.
actor SearchLibrary {
    private let url: URL
    private var database: JournalDatabase?
    private var generation = -1

    init(directory: URL) {
        url = directory.appendingPathComponent("Journal.sqlite")
    }

    /// Close the live SQLite handle and reject updates still queued for the old workspace.
    func close(through revision: Int) {
        generation = max(generation, revision)
        database = nil
    }

    func update(_ entries: [JournalEntry], revision: Int, force: Bool) throws {
        guard revision > generation else { return }
        if force {
            database = nil
            database = try JournalDatabase.rebuild(at: url, entries: entries)
        } else {
            if database == nil { database = try JournalDatabase(url: url) }
            try database?.update(entries)
        }
        generation = revision
    }

    func results(for term: String, revision: Int, entries: [JournalEntry]) -> Set<UUID> {
        if generation == revision, let database, let ids = try? database.search(term) {
            return ids
        }
        // Even a damaged search index must not make the source documents inaccessible.
        let terms = term.split(whereSeparator: \.isWhitespace)
        return Set(entries.lazy.filter { item in
            terms.allSatisfy { item.text.localizedStandardContains(String($0)) }
        }.map(\.id))
    }
}
