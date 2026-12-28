import Foundation

public struct FolderSyncResult: Sendable {
    /// Persist even after a first upload. The returned history distinguishes concurrent edits.
    public let entries: [JournalEntry]
    public let uploaded: Int
    public let downloaded: Int
    public let conflicts: Int
}

enum FolderSyncError: LocalizedError {
    case unsafePath, invalidSnapshot, pendingDownload, providerConflict, changed
    case noLibrary, innerFolder, ambiguousLibrary, occupiedFolder
    case missingMedia, invalidMedia, mediaConflict, unmanagedMedia
    case editedBackup(String)

    var errorDescription: String? {
        switch self {
        case .noLibrary: "未找到日记库。请等 iCloud 同步后重试，或选择「蕉记」文件夹。"
        case .innerFolder: "这是日记库的内部目录。请选择整个「蕉记」文件夹。"
        case .ambiguousLibrary: "所选文件夹和「蕉记」子目录各有一个日记库，请直接选择目标子目录。"
        case .occupiedFolder: "「蕉记」文件夹已有其他内容，请换一个位置。"
        case .unsafePath: "同步位置无效或包含链接。请选择一个普通文件夹。"
        case .invalidSnapshot: "同步文件内容不完整，已保留原文件。"
        case .pendingDownload: "正在从 iCloud 下载日记，请稍后再试。"
        case .providerConflict: "云盘中有未解决的文件冲突，请保留所有版本并在云盘中解决冲突。"
        case .changed: "同步时文件发生变化，请稍后再试。"
        case .missingMedia: "未找到日记引用的图片或视频。请检查 Media 文件夹和 iCloud 下载进度后重试。"
        case .invalidMedia: "图片或视频的格式不正确，已暂停同步并保留原件。"
        case .mediaConflict: "本机和备份中存在同名但内容不同的媒体文件。请先分别备份，未覆盖任一原件。"
        case .unmanagedMedia: "无法确认本机媒体原件的归属，已暂停上传。请检查文件是否被替换，并重新导入需要保留的图片或视频。"
        case let .editedBackup(day): "云盘中的 \(day).md 备份已被其他编辑器修改，未覆盖原文件。请将该文件移出备份目录后再同步。"
        }
    }
}

/// Each installation only publishes its own snapshot. Two devices can write while
/// offline without racing over a shared filename. No peer files are ever removed.
public enum FolderSync {
    private typealias Directory = WorkspaceReset.Directory
    private static let libraryName = "蕉记"
    private static let legacyDirectoryName = "BananaJournal Sync"
    static let installation: UUID = {
        let key = "journal.folderSync.replicaID"
        let preferences = UserDefaults.standard
        if let id = preferences.string(forKey: key).flatMap(UUID.init(uuidString:)) { return id }
        let id = UUID()
        preferences.set(id.uuidString, forKey: key)
        return id
    }()

    /// Resolve only the picked directory and its fixed child, without creating
    /// files, downloading snapshots or requesting access outside the selection.
    /// The caller holds the security scope and verifies the iCloud location.
    public static func libraryRoot(in selection: URL, create: Bool) throws -> URL {
        let name = selection.lastPathComponent
        let parentName = selection.pathComponents.dropLast().last?.lowercased()
        if ["database", "journals", "backups", "media"].contains(name.lowercased()) ||
            (UUID(uuidString: name) != nil && (parentName == "journals" || parentName == "backups")) {
            throw FolderSyncError.innerFolder
        }
        do {
            guard let root = try Directory(selection) else { throw FolderSyncError.noLibrary }
            return try coordinated(selection, metadataOnly: true) { _ in
                let child = try root.child(libraryName)
                let direct = try identify(root, legacyRoot: name == legacyDirectoryName)
                let nested = try child.map { try identify($0, legacyRoot: false) } ?? .absent
                let target = selection.appendingPathComponent(libraryName, isDirectory: true)
                guard direct != .found || nested != .found else { throw FolderSyncError.ambiguousLibrary }
                if direct == .found { return selection }
                if nested == .found { return target }
                guard create, direct == .absent, nested == .absent,
                      try root.version(".蕉记.icloud") == nil else { throw FolderSyncError.noLibrary }
                let destination = name == libraryName ? root : child
                if let destination {
                    for file in try destination.names() {
                        guard file == ".DS_Store" else { throw FolderSyncError.occupiedFolder }
                        try destination.checkFile(file)
                    }
                }
                return name == libraryName ? selection : target
            }
        } catch JournalMarkdownError.unsafePath {
            throw FolderSyncError.unsafePath
        }
    }

    private enum LibraryState { case absent, incomplete, found }

    private static func identify(_ root: Directory, legacyRoot: Bool) throws -> LibraryState {
        let database = try root.child("Database")
        let legacy = try legacyRoot ? root : root.child(legacyDirectoryName)
        let journals = try root.child("Journals")
        let backups = try root.child("Backups")
        _ = try root.child("Media")
        var found = false
        for directory in [database, legacy].compactMap({ $0 }) {
            for file in try directory.names() where snapshotID(placeholderName(file) ?? file) != nil {
                try directory.checkFile(file)
                found = true
            }
        }
        if found { return .found }

        // A fresh, empty library has no snapshot yet. Require the same device
        // directory in both places so an unrelated set of folders is not enough.
        if database != nil, let journals, let backups {
            for id in try journals.names() where UUID(uuidString: id) != nil {
                if try journals.child(id) != nil, try backups.child(id) != nil { return .found }
            }
        }
        // A partially hydrated folder must not become a second, nested library.
        return database != nil || legacy != nil || (journals != nil && backups != nil) ? .incomplete : .absent
    }

    /// Call serially off the main thread while holding security-scoped folder access.
    public static func exchange(_ local: [JournalEntry], in folder: URL,
                                mediaDirectory: URL? = nil) throws -> FolderSyncResult {
        try exchange(local, in: folder, replica: installation, mediaDirectory: mediaDirectory)
    }

    /// Replay edits made while exchange was running before committing its result.
    /// Transfer counts refer to the completed exchange. Publish pending edits next time.
    public static func reconcile(_ result: FolderSyncResult, base: [JournalEntry],
                                 current: [JournalEntry]) throws -> FolderSyncResult {
        guard base != current else { return result }
        try JournalDisk.validate(current)
        let previous = Dictionary(grouping: base, by: \.id)
        let pending = current.compactMap { entry -> JournalEntry? in
            guard let prior = previous[entry.id]?.first else { return entry }
            guard prior != entry else { return nil }
            // A first upload can finish after this local edit. Its predecessor
            // is then known even though the UI did not yet receive syncHistory.
            var edit = entry
            edit.syncHistory = (prior.syncHistory ?? []) + [FolderMerge.fingerprint(prior)]
            return edit
        }
        guard !pending.isEmpty else { return result }
        let changed = Set(pending.map(\.id))
        let incoming = result.entries.filter { changed.contains($0.id) }
        let replay = try FolderMerge.combine(local: pending, remote: incoming)
        let untouched = result.entries.filter { !changed.contains($0.id) }
        let existing = Set(untouched.map(\.id))
        let additions = replay.entries.filter { !existing.contains($0.id) }
        let entries = (untouched + additions).sorted(by: JournalEntry.newestFirst)
        return FolderSyncResult(entries: entries, uploaded: result.uploaded, downloaded: result.downloaded,
                                conflicts: result.conflicts + additions.count - changed.count)
    }

    static func exchange(_ local: [JournalEntry], in folder: URL, replica: UUID,
                         mediaDirectory: URL? = nil) throws -> FolderSyncResult {
        try JournalDisk.validate(local)
        guard try WorkspaceReset.Directory(folder) != nil else { throw FolderSyncError.unsafePath }
        let directory = try subdirectory("Database", in: folder)
        let pages = try subdirectory(replica.uuidString, in: subdirectory("Journals", in: folder))
        let archives = try subdirectory(replica.uuidString, in: subdirectory("Backups", in: folder))
        var files = try contents(directory).map { (file: $0, legacy: false) }
        let legacy = folder.lastPathComponent == legacyDirectoryName
            ? folder : folder.appendingPathComponent(legacyDirectoryName, isDirectory: true)
        if FileManager.default.fileExists(atPath: legacy.path) {
            files += try contents(legacy).map { (file: $0, legacy: true) }
        }

        var target = directory.appendingPathComponent("journal-\(replica.uuidString).sqlite")
        var remote = [JournalEntry]()
        var previous: Data?
        var ownEntries: [JournalEntry]?
        var hasOwnLegacySnapshot = false
        var waiting = false
        for (file, isLegacy) in files {
            let name = file.lastPathComponent
            // Some providers expose an evicted file as .<original name>.icloud.
            if let original = placeholderName(name), snapshotID(original) != nil {
                try checkFile(file)
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                waiting = true
                continue
            }
            guard let id = snapshotID(name) else { continue }
            try checkFile(file)
            if try needsDownload(file) {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                waiting = true
                continue
            }
            let bytes = try coordinated(file) { url in
                try checkDirectory(file.deletingLastPathComponent())
                try checkFile(url)
                return try Data(contentsOf: url)
            }
            let decoded: [JournalEntry]
            do { decoded = try JournalDatabase.decode(bytes) }
            catch let error as JournalError { throw error }
            catch { throw FolderSyncError.invalidSnapshot }
            remote += decoded
            if !isLegacy && id == replica && file.pathExtension == "sqlite" {
                // File providers can normalize the case of UUIDs. Use the exact
                // path we read and never pick arbitrarily between duplicates.
                guard previous == nil else { throw FolderSyncError.changed }
                target = file
                previous = bytes
                ownEntries = decoded
            } else if id == replica { hasOwnLegacySnapshot = true }
        }
        guard !waiting else { throw FolderSyncError.pendingDownload }

        let result = try FolderMerge.combine(local: local, remote: remote)
        // A download also changes this device's backup, even when no new entry
        // needs to be announced to peers. Only SQLite participates in merging.
        guard !result.entries.isEmpty || ownEntries != nil || hasOwnLegacySnapshot else { return result }
        let data = try ownEntries == result.entries ? nil : JournalDatabase.encode(result.entries)
        let media = try FolderMedia(entries: result.entries, from: folder, to: mediaDirectory,
                                    localEntries: local, previous: ownEntries ?? [])
        try backupPages(result.entries, previous: ownEntries ?? [], in: pages) {
            // Never publish a database that points at a partially transferred video.
            // Immutable originals are shared by snapshots, trash and historical BAKs.
            try media.transfer()
            guard let data else { return }
            if let previous { try archive(previous, in: archives) }
            try coordinated(target, writing: true) { url in
                try checkDirectory(directory)
                // A provider update may have arrived since enumeration.
                if let previous {
                    try checkFile(url)
                    guard try !needsDownload(url), try Data(contentsOf: url) == previous else {
                        throw FolderSyncError.changed
                    }
                } else if try JournalMarkdownFiles.exists(url) {
                    throw FolderSyncError.changed
                }
                try data.write(to: url, options: .atomic)
            }
        }
        return result
    }

    static func contents(_ directory: URL) throws -> [URL] {
        try checkDirectory(directory)
        return try coordinated(directory, metadataOnly: true) { url in
            try checkDirectory(url)
            return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
    }

    static func subdirectory(_ name: String, in parent: URL) throws -> URL {
        let directory = parent.appendingPathComponent(name, isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try coordinated(directory, writing: true) { url in
                try checkDirectory(parent)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                            attributes: [.posixPermissions: 0o700])
                }
            }
        }
        try checkDirectory(directory)
        return directory
    }

    private static func placeholderName(_ name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        return String(name.dropFirst().dropLast(7))
    }

    private static func snapshotID(_ name: String) -> UUID? {
        guard name.hasPrefix("journal-"), let dot = name.lastIndex(of: "."),
              name[dot...] == ".sqlite" || name[dot...] == ".json" else { return nil }
        return UUID(uuidString: String(name[..<dot].dropFirst("journal-".count)))
    }

    static func needsDownload(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [
            .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey
        ])
        guard values.ubiquitousItemHasUnresolvedConflicts != true else { throw FolderSyncError.providerConflict }
        return values.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    static func checkDirectory(_ url: URL) throws {
        guard url.isFileURL,
              try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw FolderSyncError.unsafePath }
    }

    static func checkFile(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.referenceCount] as? Int ?? 1) == 1 else { throw FolderSyncError.unsafePath }
    }

    static func coordinated<T>(_ url: URL, writing: Bool = false, metadataOnly: Bool = false, deleting: Bool = false,
                               _ action: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, Error>?
        func access(_ resolved: URL) {
            result = Result {
                guard resolved.standardizedFileURL.path == url.standardizedFileURL.path else {
                    throw FolderSyncError.changed
                }
                return try action(resolved)
            }
        }
        if writing || deleting {
            coordinator.coordinate(writingItemAt: url, options: deleting ? .forDeleting : [],
                                   error: &coordinationError, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: url,
                                   options: metadataOnly ? .immediatelyAvailableMetadataOnly : [],
                                   error: &coordinationError, byAccessor: access)
        }
        if let error = coordinationError { throw error }
        guard let result else { throw FolderSyncError.changed }
        return try result.get()
    }
}
