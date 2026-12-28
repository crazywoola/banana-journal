import CryptoKit
import Foundation

/// A self-contained, file-backed transfer. Hold this object until the system
/// exporter completes or cancels, then release it to remove the private staging area.
public final class JournalLibraryArchive: Sendable {
    public let url: URL
    public let warnings: [String]

    private struct Manifest: Codable {
        let version: Int
        let replica: UUID
        let count: Int
        let backups: Int
        let missingHistoricalMedia: Int
    }

    private enum Failure: LocalizedError {
        case missingMedia, unreadablePage, wrongFolder
        var errorDescription: String? {
            switch self {
            case .missingMedia: "日记或回收站中的媒体原件缺失。请先完成同步并恢复原件，再导出整库。"
            case .unreadablePage: "日记文件缺失或内容已变更。请重新读取 Markdown 后再导出。"
            case .wrongFolder: "请选择解压后包含 BananaJournal.json 和 Database 的整库文件夹。"
            }
        }
    }

    private init(url: URL, warnings: [String]) {
        self.url = url
        self.warnings = warnings
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// The caller owns security-scoped access to historyRoot, when connected.
    public static func create(entries: [JournalEntry], markdown: URL, media: URL,
                              historyRoot: URL? = nil, progress: JournalProgress? = nil) throws -> JournalLibraryArchive {
        try build(entries: entries, markdown: markdown, media: media, historyRoot: historyRoot,
                  owner: historyRoot == nil ? nil : FolderSync.installation, progress: progress)
    }

    static func build(entries: [JournalEntry], markdown: URL, media: URL, historyRoot: URL?,
                      owner: UUID?, progress: JournalProgress?) throws -> JournalLibraryArchive {
        try JournalDisk.validate(entries)
        try Task.checkCancellation()
        let folder = try WorkspaceReset.Directory(markdown)
        let versions = try pageVersions(in: folder)
        progress?(0, 100)
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keep = false
        defer { if !keep { try? files.removeItem(at: work) } }
        let url = work.appendingPathComponent("BananaJournal.zip")
        let zip = try JournalZIP(url: url)
        // An archive has its own replica. Connecting it can never overwrite a
        // device's current sync snapshot, even on the exporting device.
        let replica = UUID()
        let database = work.appendingPathComponent("journal-\(replica).sqlite")
        try JournalDatabase.writeSnapshot(entries, to: database) { done, total in
            if total > 0 { progress?(done * 20 / total, 100) }
        }
        try zip.add(file: database, path: "Database/" + database.lastPathComponent)
        try files.removeItem(at: database)
        progress?(20, 100)

        let json = work.appendingPathComponent("Journal.json")
        try writeJSON(entries, to: json, progress: progress)
        try zip.add(file: json, path: "Journal.json")
        try files.removeItem(at: json)
        progress?(30, 100)

        let pages = Dictionary(grouping: entries.lazy.filter { $0.deletedAt == nil }, by: \.day)
        // A second editor may have added a new day since the last refresh.
        // Don't let a stale in-memory snapshot silently omit those records.
        if let folder {
            for name in versions.keys {
                let day = String(name.dropLast(3))
                guard pages[day] == nil else { continue }
                let reader = try folder.reader(name)
                defer { try? reader.close() }
                let prefix = try reader.read(upToCount: 4) ?? Data()
                guard prefix.isEmpty || prefix == Data([0xef, 0xbb, 0xbf]) else { throw Failure.unreadablePage }
            }
        }
        let pageProgress = JournalProgressReporter(total: pages.count) { done, total in
            if total > 0 { progress?(30 + done * 20 / total, 100) }
        }
        for (index, day) in pages.keys.sorted().enumerated() {
            try Task.checkCancellation()
            guard let folder else { throw Failure.unreadablePage }
            let rows = (pages[day] ?? []).sorted(by: JournalEntry.newestFirst)
            try autoreleasepool {
                // Preserve the exact editable file, including line endings and formatting.
                let original = try readPage(day, in: folder, rows: rows)
                try zip.add(original, path: "Journals/\(day).md")
                // Sync pages are one level deeper and need different relative media links.
                try zip.add(JournalMarkdownCodec.encode(rows, mediaPath: "../../Media"),
                            path: "Journals/\(replica)/\(day).md")
            }
            pageProgress.completed(index + 1)
        }
        progress?(50, 100)

        var history = History()
        if let historyRoot, let owner {
            history = try addHistory(from: historyRoot, owner: owner, replica: replica, to: zip)
        }
        let required = Set(entries.lazy.flatMap(\.media))
        var skipped = 0
        var sources = [(file: URL, item: JournalMedia, local: Bool)]()
        var totalBytes: Int64 = 0
        for item in required.union(history.media).sorted(by: { $0.filename < $1.filename }) {
            try Task.checkCancellation()
            let cloudMedia = historyRoot?.appendingPathComponent("Media", isDirectory: true)
            let local = try? item.existingURL(in: media)
            let source = local ?? cloudMedia.flatMap { try? item.existingURL(in: $0) }
            guard let source, (try? FolderSync.needsDownload(source)) == false,
                  let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
                if required.contains(item) { throw Failure.missingMedia }
                skipped += 1
                continue
            }
            sources.append((source, item, local != nil))
            totalBytes += Int64(size)
        }
        progress?(55, 100)
        var completed: Int64 = 0
        var last = 55
        for source in sources {
            try zip.add(file: source.file, path: "Media/" + source.item.filename,
                        media: source.item, requireOwnership: source.local) { bytes in
                completed += Int64(bytes)
                let value = min(99, 55 + Int(44 * Double(completed) / Double(totalBytes)))
                if value > last { last = value; progress?(value, 100) }
            }
        }
        let manifest = Manifest(version: 1, replica: replica, count: entries.count,
                                backups: history.count, missingHistoricalMedia: skipped)
        try zip.add(JSONEncoder().encode(manifest), path: "BananaJournal.json")
        try zip.finish()
        // A video may have taken minutes to stream. Check all the page versions
        // again, including new dates and pages already added to the archive.
        guard try pageVersions(in: WorkspaceReset.Directory(markdown)) == versions else {
            throw Failure.unreadablePage
        }
        var warnings = [String]()
        if history.incomplete { warnings.append("部分本机历史备份不可用或未下载，未收入 ZIP。") }
        if skipped > 0 { warnings.append("有 \(skipped) 个仅在历史备份中引用的媒体原件不可用，旧版本可能无法完整恢复。") }
        keep = true
        progress?(100, 100)
        return JournalLibraryArchive(url: url, warnings: warnings)
    }

    static func pageVersions(in folder: WorkspaceReset.Directory?) throws -> [String: String] {
        guard let folder else { return [:] }
        var versions = [String: String]()
        for name in try folder.names() where name.hasSuffix(".md") && CalendarDay.date(String(name.dropLast(3))) != nil {
            try Task.checkCancellation()
            guard let version = try folder.version(name) else { throw Failure.unreadablePage }
            versions[name] = version
        }
        return versions
    }

    /// External editors may keep a BOM, CRLF or an unmarked first entry.
    /// Compare decoded contents to the snapshot before exporting the original.
    private static func readPage(_ day: String, in folder: WorkspaceReset.Directory,
                                 rows: [JournalEntry]) throws -> Data {
        let reader = try folder.reader(day + ".md")
        defer { try? reader.close() }
        let canonical = JournalMarkdownCodec.encode(rows)
        guard let bytes = try reader.read(upToCount: canonical.count * 2 + 65_536),
              try reader.read(upToCount: 1)?.isEmpty != false else { throw Failure.unreadablePage }
        if bytes == canonical { return bytes }
        let blocks = try JournalMarkdownCodec.decode(bytes)
        guard blocks.count == rows.count else { throw Failure.unreadablePage }
        var byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        for block in blocks {
            guard let id = block.id else { continue }
            guard let row = byID.removeValue(forKey: id), row.text == block.text,
                  row.media == block.media else { throw Failure.unreadablePage }
        }
        if !byID.isEmpty {
            guard byID.count == 1, let row = byID.values.first, let first = blocks.first,
                  first.id == nil, row.text == first.text, row.media == first.media else { throw Failure.unreadablePage }
        }
        return bytes
    }

    /// Stream the same version-one archive that JournalDisk.decode accepts.
    private static func writeJSON(_ entries: [JournalEntry], to url: URL, progress: JournalProgress?) throws {
        try Data(#"{"entries":["#.utf8).write(to: url, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        try output.seekToEnd()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var buffer = Data()
        let reporter = JournalProgressReporter(total: entries.count) { done, count in
            if count > 0 { progress?(20 + done * 10 / count, 100) }
        }
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            if index > 0 { buffer.append(44) }
            buffer.append(try encoder.encode(entry))
            if buffer.count >= 512 * 1024 {
                try output.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            reporter.completed(index + 1)
        }
        buffer.append(contentsOf: #"],"version":1}"#.utf8)
        try output.write(contentsOf: buffer)
        try output.close()
    }

    private struct History {
        var count = 0
        var media = Set<JournalMedia>()
        var incomplete = false
    }

    /// Only this device's named and validated recovery points are eligible.
    private static func addHistory(from root: URL, owner: UUID, replica: UUID, to zip: JournalZIP) throws -> History {
        var history = History()
        let backups = root.appendingPathComponent("Backups", isDirectory: true)
        let folder = backups.appendingPathComponent(owner.uuidString, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return history }
        guard let source = try WorkspaceReset.Directory(folder) else { throw FolderSyncError.changed }
        let files = try FolderSync.contents(folder).sorted { $0.lastPathComponent > $1.lastPathComponent }
        for file in files {
            try Task.checkCancellation()
            let name = file.lastPathComponent
            if name.hasPrefix(".bj-") && name.hasSuffix(".sqlite.bak.icloud") { history.incomplete = true }
            guard history.count < 3,
                  let match = name.wholeMatch(of: #/bj-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{6}-([0-9a-f]{64})\.sqlite\.bak/#)
            else { continue }
            let items: [JournalEntry]
            let version: String
            do {
                guard let before = try source.version(name) else { throw FolderSyncError.changed }
                version = before
                guard try !FolderSync.needsDownload(file) else { throw FolderSyncError.pendingDownload }
                let input = try source.reader(name)
                defer { try? input.close() }
                var hash = SHA256()
                while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty {
                    try Task.checkCancellation()
                    hash.update(data: chunk)
                }
                let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard digest == match.1 else { throw JournalError.invalid }
                items = try JournalDatabase.readSnapshot(at: file)
            } catch is CancellationError { throw CancellationError() }
            catch { history.incomplete = true; continue }
            try zip.add(file: file, path: "Backups/\(replica)/" + name)
            guard try WorkspaceReset.Directory(folder)?.version(name) == version else { throw FolderSyncError.changed }
            history.media.formUnion(items.lazy.flatMap(\.media))
            history.count += 1
        }
        return history
    }

    /// Never run a sync against the chosen folder. Only read this export's
    /// manifest and database. Media is copied separately after user confirmation.
    public static func read(from folder: URL) throws -> [JournalEntry] {
        guard let root = try WorkspaceReset.Directory(folder),
              try root.version("BananaJournal.json") != nil else { throw Failure.wrongFolder }
        let fileHandle = try root.reader("BananaJournal.json")
        defer { try? fileHandle.close() }
        guard let bytes = try fileHandle.read(upToCount: 16_385), bytes.count <= 16_384 else { throw Failure.wrongFolder }
        let metadata = try JSONDecoder().decode(Manifest.self, from: bytes)
        guard metadata.version == 1 else { throw JournalError.incompatible }
        let directory = folder.appendingPathComponent("Database", isDirectory: true)
        try FolderSync.checkDirectory(directory)
        let file = directory.appendingPathComponent("journal-\(metadata.replica).sqlite")
        try FolderSync.checkFile(file)
        let entries = try JournalDatabase.readSnapshot(at: file)
        guard entries.count == metadata.count else { throw JournalError.invalid }
        return entries
    }
}
