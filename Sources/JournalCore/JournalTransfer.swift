import Foundation

/// Compare a snapshot against the loaded Markdown library without writing anything.
/// The UI can preview existing IDs separately and import just the new records.
public struct JournalTransfer: Sendable {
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
               local.day == entry.day, local.mood == entry.mood, local.text == entry.text { continue }

            // Ignore timestamps and sync-only changes when identifying a recovery.
            // The same backup on two devices therefore creates just one copy.
            let mood = entry.mood ?? ""
            let key = "recovery:\(entry.id):\(entry.day):\(mood.utf8.count):\(mood)\(entry.text)"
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
