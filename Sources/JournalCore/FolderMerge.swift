import CryptoKit
import Foundation

/// A missing record is never a deletion. Each device carries the digests of versions
/// it has already seen so an old snapshot cannot roll back a newer edit or deletion.
enum FolderMerge {
    static func combine(local: [JournalEntry], remote: [JournalEntry],
                        conflictCreated: (UUID, UUID) -> Void = { _, _ in }) throws -> FolderSyncResult {
        let localByID = Dictionary(grouping: local, by: \.id)
        let remoteByID = Dictionary(grouping: remote, by: \.id)
        var entries = [UUID: JournalEntry]()
        var copies = [(UUID, JournalEntry)]()

        for id in Set(localByID.keys).union(remoteByID.keys) {
            // Polling usually finds identical snapshots. Avoid re-hashing unchanged text.
            if let saved = localByID[id]?.first, saved.syncHistory?.isEmpty == false,
               remoteByID[id]?.allSatisfy({ $0 == saved }) == true {
                entries[id] = saved
                continue
            }
            let versions = (localByID[id] ?? []) + (remoteByID[id] ?? [])
            var revisions = [String: JournalEntry]()
            var ancestors = Set<String>()
            for entry in versions {
                let revision = fingerprint(entry)
                revisions[revision] = entry
                for prior in entry.syncHistory ?? [] where prior != revision {
                    ancestors.insert(prior)
                }
            }

            // Only incomparable heads are concurrent. Clocks decide presentation order,
            // never which of two different journal texts to throw away.
            let heads = revisions.filter { !ancestors.contains($0.key) }.sorted { a, b in
                let lhs = a.value, rhs = b.value
                if (lhs.deletedAt == nil) != (rhs.deletedAt == nil) { return lhs.deletedAt != nil }
                if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
                return a.key > b.key
            }
            guard let primary = heads.first else { throw FolderSyncError.invalidSnapshot }
            var winner = primary.value
            winner.syncHistory = ancestors.union(revisions.keys).sorted()
            entries[id] = winner

            // Preserve distinct texts with their own deletion state. Two devices
            // may both edit then trash a record offline and later want to restore it.
            // Identical independent imports and favorite-only edits need no duplicate.
            var seen = [winner]
            for (revision, version) in heads.dropFirst() {
                guard !seen.contains(where: {
                    $0.day == version.day && $0.text == version.text && $0.mood == version.mood
                        && $0.media == version.media
                }) else { continue }
                seen.append(version)
                var copy = version
                // Devices resolving the same conflict independently choose the same ID.
                copy.id = UUID.stable("conflict:" + revision)
                copy.sourceID = nil
                copy.sourceHash = nil
                copy.syncHistory = [fingerprint(copy)]
                copies.append((id, copy))
            }
        }

        var conflicts = 0
        for (parent, copy) in copies where entries[copy.id] == nil {
            entries[copy.id] = copy
            conflictCreated(parent, copy.id)
            conflicts += 1
        }
        let ordered = entries.values.sorted(by: JournalEntry.newestFirst)
        var uploaded = 0, downloaded = 0
        for entry in ordered {
            if remoteByID[entry.id]?.contains(entry) != true { uploaded += 1 }
            var original = localByID[entry.id]?.first
            original?.syncHistory = entry.syncHistory
            if original != entry { downloaded += 1 }
        }
        return FolderSyncResult(entries: ordered, uploaded: uploaded, downloaded: downloaded, conflicts: conflicts)
    }

    // Length prefixes distinguish arbitrary user text, including nulls and newlines.
    // Date bit patterns avoid JSON formatting, locale, and timezone differences.
    static func fingerprint(_ entry: JournalEntry) -> String {
        func timestamp(_ date: Date) -> String { String(date.timeIntervalSinceReferenceDate.bitPattern) }
        var fields: [String?] = [
            entry.id.uuidString, entry.day, timestamp(entry.createdAt), timestamp(entry.modifiedAt),
            entry.text, entry.mood, entry.isStarred ? "1" : "0", entry.deletedAt.map(timestamp),
            entry.sourceID, entry.sourceHash
        ]
        // No trailing field for text-only records. Preserve pre-media ancestry exactly.
        for item in entry.media { fields.append(item.filename) }
        var bytes = Data()
        for field in fields {
            guard let field else { bytes.append(0); continue }
            bytes.append(contentsOf: "\(field.utf8.count):".utf8)
            bytes.append(contentsOf: field.utf8)
        }
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }
}

extension UUID {
    /// Deterministic UUIDv8 for the same imported block or recovered conflict.
    static func stable(_ value: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
