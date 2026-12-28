import Darwin
import Foundation

/// Compare a snapshot against the loaded Markdown library without writing anything.
/// The UI can preview existing IDs separately and import just the new records.
public struct JournalTransfer: Sendable {
    /// A pre-existing, same-named file may be a user replacement. Never turn
    /// that file into an attachment by importing a database reference alone.
    public static func validateMedia(for entries: [JournalEntry], in folder: URL) throws {
        let items = Set(entries.lazy.flatMap(\.media))
        guard !items.isEmpty else { return }
        guard let directory = try WorkspaceReset.Directory(folder) else { throw FolderSyncError.missingMedia }
        for item in items {
            guard try directory.version(item.filename) != nil else { throw FolderSyncError.missingMedia }
            guard try MediaOwnership.managed(item, in: directory) else { throw FolderSyncError.unmanagedMedia }
        }
    }

    /// Restore may finish copying before a concurrent Markdown edit causes
    /// the actual merge to fail. Keep repairs, drafts, trash and external
    /// references. Uncertain ownership or a changed file always means keep it.
    public static func rollbackMedia(_ installed: [JournalMedia: String], existing: [JournalEntry],
                                     draft: JournalDraft, markdown: URL, in media: URL) throws {
        guard !installed.isEmpty, let directory = try WorkspaceReset.Directory(media) else { return }
        var protected = Set(existing.lazy.flatMap(\.media).map { $0.filename.lowercased() })
        protected.formUnion((draft.media + (draft.edit?.media ?? [])).map { $0.filename.lowercased() })
        func preserveLinks(_ text: String) {
            guard text.contains(".") else { return }
            for name in text.matches(of: #/[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.[a-zA-Z0-9]{3,4}/#) {
                protected.insert(name.0.lowercased())
            }
        }
        preserveLinks(draft.text)
        if let edit = draft.edit { preserveLinks(edit.text) }
        for row in existing where row.deletedAt != nil { preserveLinks(row.text) }

        // On-disk pages can now contain an edit that was absent in the preview.
        guard let pages = try WorkspaceReset.Directory(markdown) else { throw JournalMarkdownError.changed }
        let versions = try JournalLibraryArchive.pageVersions(in: pages)
        for name in versions.keys {
            try autoreleasepool {
                let input = try pages.reader(name)
                defer { try? input.close() }
                guard let text = String(data: try input.readToEnd() ?? Data(), encoding: .utf8) else {
                    throw JournalMarkdownError.changed
                }
                preserveLinks(text)
            }
        }
        guard try JournalLibraryArchive.pageVersions(in: WorkspaceReset.Directory(markdown)) == versions else {
            throw JournalMarkdownError.changed
        }
        for (item, created) in installed where !protected.contains(item.filename.lowercased()) {
            guard (try? MediaOwnership.managed(item, in: directory)) == true,
                  (try? directory.version(item.filename)) == created else { continue }
            guard unlinkat(directory.fd, item.filename, 0) == 0 else { throw JournalMarkdownError.changed }
        }
    }

    /// These rows are for media copying only. Never replace a local entry
    /// when all that is missing is one of its referenced original files.
    public static func missingMedia(existing: [JournalEntry], available: Set<JournalMedia>, in folder: URL) -> [JournalEntry] {
        var unchecked = available
        var repairs = [JournalEntry]()
        for entry in existing where !entry.media.isEmpty {
            let missing = entry.media.filter {
                unchecked.remove($0) != nil && (try? $0.existingURL(in: folder)) == nil
            }
            guard !missing.isEmpty else { continue }
            var row = entry
            row.media = missing
            repairs.append(row)
        }
        return repairs
    }

    /// Restore only active content, independently of the original sync lineage.
    /// A newer edit or deletion on another device must not absorb a recovered copy.
    public static func recover(_ incoming: [JournalEntry], existing: [JournalEntry]) throws -> [JournalEntry] {
        try JournalDisk.validate(existing)
        try JournalDisk.validate(incoming)
        let current = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var copies = [JournalEntry]()
        var restoredIDs = [UUID: UUID]()
        for entry in incoming where entry.deletedAt == nil {
            if let local = current[entry.id], local.deletedAt == nil,
               local.day == entry.day, local.mood == entry.mood, local.text == entry.text,
               local.media == entry.media { continue }

            // Ignore timestamps and sync-only changes when identifying a recovery.
            // The same backup on two devices therefore creates just one copy.
            let mood = entry.mood ?? ""
            let namespace = entry.media.isEmpty ? "recovery" :
                "media-recovery:" + entry.media.map(\.filename).joined(separator: ",")
            let key = "\(namespace):\(entry.id):\(entry.day):\(mood.utf8.count):\(mood)\(entry.text)"
            var copyID = UUID.stable(key)
            while current[copyID]?.deletedAt != nil {
                copyID = UUID.stable("recovery:\(copyID)")
            }
            restoredIDs[entry.id] = copyID
            guard current[copyID] == nil else { continue }
            var copy = entry
            copy.id = copyID
            copy.sourceID = nil
            copy.sourceHash = nil
            copy.syncHistory = nil
            copies.append(copy)
        }
        // Build the complete ID map first so forward references and cycles
        // survive a fresh-device restore, including across multiple days.
        for i in copies.indices {
            copies[i].text = JournalReference.remapping(copies[i].text, with: restoredIDs)
        }
        return copies
    }

    public let additions: [JournalEntry]
    public let replacements: [JournalEntry]
    /// A conflict copy sometimes contains the *local* text. It must never be
    /// imported without also applying the resolved version of its parent.
    public let conflictCopies: [JournalEntry]
    public var conflicts: Int { conflictCopies.count }
    public func selected(includeUpdates: Bool) -> [JournalEntry] {
        includeUpdates ? additions + replacements + conflictCopies : additions
    }

    public init(existing: [JournalEntry], incoming: [JournalEntry]) throws {
        try JournalDisk.validate(existing)
        try JournalDisk.validate(incoming)
        let current = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var parents = Set<UUID>(), copies = Set<UUID>()
        let result = try FolderMerge.combine(local: existing, remote: incoming) { parent, copy in
            parents.insert(parent)
            copies.insert(copy)
        }
        additions = result.entries.filter { current[$0.id] == nil && !copies.contains($0.id) }
        conflictCopies = result.entries.filter { copies.contains($0.id) }
        replacements = result.entries.filter { candidate in
            guard var old = current[candidate.id] else { return false }
            if parents.contains(candidate.id) { return true }
            old.syncHistory = candidate.syncHistory
            return old != candidate
        }
    }
}
