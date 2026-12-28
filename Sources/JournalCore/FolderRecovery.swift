import CryptoKit
import Foundation

extension FolderSync {
    /// The last three validated revisions are manual recovery points, never
    /// merge candidates. Include a content digest so foreign edits survive pruning.
    static func archive(_ previous: Data, in directory: URL, now: Date = Date()) throws {
        let digest = checksum(previous)
        let older = try contents(directory).compactMap(RecoveryPoint.init).sorted { $0.name > $1.name }
        // A prior attempt may have completed the backup just before failing to publish.
        if let latest = older.first, latest.digest == digest {
            try latest.requireDownloadIfNeeded()
            let bytes = try coordinated(latest.url) { url in
                try checkFile(url)
                return try Data(contentsOf: url)
            }
            if bytes == previous { return }
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        // DateFormatter rounds to milliseconds. Format only whole seconds
        // so .9998 cannot sort after the first backups of the next second.
        let micros = Int(now.timeIntervalSince1970 * 1_000_000)
        let seconds = Date(timeIntervalSince1970: Double(micros / 1_000_000))
        let suffix = String(format: "%06d", micros % 1_000_000)
        let name = "bj-\(formatter.string(from: seconds))-\(suffix)-\(digest).sqlite.bak"
        let target = directory.appendingPathComponent(name)
        let expired = older.dropFirst(2)
        for item in expired { try item.requireDownloadIfNeeded() }
        try coordinated(target, writing: true) { url in
            try checkDirectory(directory.deletingLastPathComponent())
            try checkDirectory(directory)
            guard try !JournalMarkdownFiles.exists(url) else { throw FolderSyncError.changed }
            try previous.write(to: url, options: .atomic)
        }

        for item in expired {
            try coordinated(item.url, deleting: true) { url in
                try checkDirectory(directory.deletingLastPathComponent())
                try checkDirectory(directory)
                try checkFile(url)
                let data = try Data(contentsOf: url)
                guard checksum(data) == item.digest,
                      data.starts(with: "SQLite format 3\0".utf8),
                      (try? JournalDatabase.decode(data)) != nil else { return }
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct RecoveryPoint {
        let url: URL
        let name: String
        let digest: String
        let placeholder: Bool

        init?(_ url: URL) {
            let raw = url.lastPathComponent
            placeholder = raw.hasPrefix(".") && raw.hasSuffix(".icloud")
            name = placeholder ? String(raw.dropFirst().dropLast(7)) : raw
            guard let match = name.wholeMatch(of: #/bj-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{6}-([0-9a-f]{64})\.sqlite\.bak/#) else { return nil }
            self.url = url
            digest = String(match.1)
        }

        func requireDownloadIfNeeded() throws {
            try FolderSync.checkFile(url)
            if try placeholder || FolderSync.needsDownload(url) {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
                throw FolderSyncError.pendingDownload
            }
        }
    }
}
