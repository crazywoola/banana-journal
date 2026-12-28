import Foundation

extension FolderSync {
    private struct PageWrite {
        let url: URL
        let before: Data?
        let after: Data?
    }

    /// Only edit our own pages. A trusted prior SQLite snapshot describes exactly
    /// which files we own and what their last exported bytes should have been.
    static func backupPages(_ entries: [JournalEntry], previous: [JournalEntry], in pages: URL,
                            publishDatabase: () throws -> Void) throws {
        let names = try coordinated(pages, metadataOnly: true) { url in
            try checkDirectory(url)
            return Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
        }
        let old = Dictionary(grouping: previous.filter { $0.deletedAt == nil }, by: \.day)
        let new = Dictionary(grouping: entries.filter { $0.deletedAt == nil }, by: \.day)
        var changes = [PageWrite]()
        for day in Set(old.keys).union(new.keys).sorted() {
            let name = day + ".md"
            let url = pages.appendingPathComponent(name)
            let placeholder = "." + name + ".icloud"
            let prior = old[day] ?? []
            let desired = new[day] ?? []

            // Don't read (or cause iCloud to download) thousands of unchanged
            // pages every minute. A missing page gets repaired on the next sync.
            if names.contains(name) || names.contains(placeholder),
               prior.elementsEqual(desired, by: {
                   $0.id == $1.id && $0.media == $1.media && $0.text.utf8.elementsEqual($1.text.utf8)
               }) {
                continue
            }
            if names.contains(placeholder) {
                let file = pages.appendingPathComponent(placeholder)
                try checkFile(file)
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                throw FolderSyncError.pendingDownload
            }
            var existing: Data?
            if names.contains(name) {
                try checkFile(url)
                if try needsDownload(url) {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url)
                    throw FolderSyncError.pendingDownload
                }
                existing = try coordinated(url) { file in
                    try checkDirectory(pages.deletingLastPathComponent())
                    try checkDirectory(pages)
                    try checkFile(file)
                    return try Data(contentsOf: file)
                }
            }
            let next = desired.isEmpty ? nil : JournalMarkdownCodec.encode(desired, mediaPath: "../../Media")
            if existing == next { continue } // Also handles an interrupted export.
            if let existing, prior.isEmpty || existing != JournalMarkdownCodec.encode(prior, mediaPath: "../../Media") {
                throw FolderSyncError.editedBackup(day)
            }
            changes.append(PageWrite(url: url, before: existing, after: next))
        }

        // Preflight every page before touching any of them. Publish the single
        // database that peers consume last. A failed write can be retried safely.
        var completed = 0
        do {
            for change in changes {
                try replacePage(change.url, expected: change.before, with: change.after)
                completed += 1
            }
            try publishDatabase()
        } catch {
            for change in changes.prefix(completed).reversed() {
                // Never undo another editor's changes, even during rollback.
                try? replacePage(change.url, expected: change.after, with: change.before)
            }
            throw error
        }
    }

    private static func replacePage(_ url: URL, expected: Data?, with bytes: Data?) throws {
        try coordinated(url, writing: true, deleting: bytes == nil) { target in
            let pages = target.deletingLastPathComponent()
            try checkDirectory(pages.deletingLastPathComponent())
            try checkDirectory(pages)
            if try JournalMarkdownFiles.exists(target) {
                guard try !needsDownload(target), try Data(contentsOf: target) == expected else {
                    throw FolderSyncError.changed
                }
            } else if expected != nil { throw FolderSyncError.changed }
            if let bytes {
                try bytes.write(to: target, options: .atomic)
            } else {
                try FileManager.default.removeItem(at: target)
            }
        }
    }
}
