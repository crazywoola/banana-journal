import Darwin
import Foundation

public enum WorkspaceResetError: LocalizedError {
    /// Do not reconnect or rewrite a cached draft until recovery succeeds.
    case recoveryPending

    public var errorDescription: String? {
        "工作区重置尚未完成，已暂停写入。请检查文件权限和可用空间后重试。"
    }
}

public extension JournalDisk {
    /// Treat an unreadable workspace as disconnected, even if preferences still
    /// contain a bookmark after an interrupted reset.
    var isDetached: Bool {
        (try? WorkspaceReset.isDetached(directory)) ?? true
    }

    func detachWorkspace() throws {
        try WorkspaceReset.setDetached(true, at: directory)
    }

    func allowWorkspaceConnection() throws {
        try WorkspaceReset.setDetached(false, at: directory)
    }

    /// Close SQLite and pause background writers before resetting. No sync
    /// bookmark, external backup, or user preference is read or removed here.
    func resetWorkspace() throws {
        try markdown.resetWorkspace()
    }
}

/// Both app-owned locations are on the same device. A single directory rename
/// commits all moves. No paths are decoded from possibly damaged journal files.
enum WorkspaceReset {
    private static let pending = ".WorkspaceReset"
    private static let committed = ".WorkspaceResetCommitted"
    private static let marker = "WorkspaceDetached"
    private static let metadata: Set<String> = [
        "JournalIndex.json", "JournalUndo.json", "Journal.json", "Draft.json", "QuickDraft.json", "DraftMedia.json",
        "SavedCollections.json", "Journal.sqlite", "Journal.sqlite-wal", "Journal.sqlite-shm", "Journal.sqlite-journal"
    ]

    private static func isMetadata(_ name: String) -> Bool {
        let prefix = "Draft.json.damaged-"
        return metadata.contains(name) ||
            (name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil)
    }

    private static func isPage(_ name: String) -> Bool {
        name.hasSuffix(".md") && CalendarDay.date(String(name.dropLast(3))) != nil
    }

    private static func mediaDirectory(_ files: JournalMarkdownFiles) throws -> Directory? {
        try Directory(files.markdownDirectory.deletingLastPathComponent().appendingPathComponent("Media"))
    }

    private static func stagedMedia(_ name: String) -> JournalMedia? {
        guard name.hasPrefix("media-") else { return nil }
        return JournalMedia(filename: String(name.dropFirst("media-".count)))
    }

    static func isDetached(_ url: URL) throws -> Bool {
        guard let root = try Directory(url) else { return false }
        do { try root.checkFile(marker); return true }
        catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
            return false
        }
    }

    static func setDetached(_ value: Bool, at url: URL) throws {
        guard let root = try Directory(url, create: value) else { return }
        if value {
            // Presence alone is the marker. Never truncate an existing file.
            let file = openat(root.fd, marker, O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW | O_WRONLY, 0o600)
            if file < 0 {
                guard errno == EEXIST else { throw failure() }
                return try root.checkFile(marker)
            }
            defer { close(file) }
            guard fsync(file) == 0 else { throw failure() }
        } else {
            guard try isDetached(url) else { return }
            try root.checkFile(marker)
            guard unlinkat(root.fd, marker, 0) == 0 else { throw failure() }
        }
    }

    static func run(_ files: JournalMarkdownFiles) throws {
        _ = try recover(files)
        let pages = try Directory(files.markdownDirectory)
        let dates = try pages?.names().filter(isPage) ?? []
        let media = try mediaDirectory(files)
        let candidates = try media?.names().compactMap(JournalMedia.init(filename:)) ?? []
        guard let root = try Directory(files.directory, create: !dates.isEmpty || !candidates.isEmpty) else { return }
        let records = try root.names().filter(isMetadata)
        for name in records { try root.checkFile(name) }
        for name in dates { try pages?.checkFile(name) }
        let originals = try candidates.filter { item in
            guard let media else { return false }
            return try MediaOwnership.managed(item, in: media)
        }
        guard !records.isEmpty || !dates.isEmpty || !originals.isEmpty else { return }

        guard mkdirat(root.fd, pending, 0o700) == 0 else { throw failure() }
        do {
            guard let stage = try root.child(pending) else { throw JournalMarkdownError.recovery }
            for name in records { try root.move(name, to: stage) }
            for name in dates { try pages?.move(name, to: stage) }
            for item in originals {
                guard let media else { throw JournalMarkdownError.changed }
                try media.move(item.filename, to: stage, as: "media-" + item.filename)
                // Recheck the exact file moved into the private staging directory.
                // A substitution since preflight must roll the transaction back.
                guard try MediaOwnership.managed(item, in: stage, staged: true) else {
                    throw JournalMarkdownError.changed
                }
            }
            try root.move(pending, to: root, as: committed)
        } catch {
            // Never overwrite a page that an external editor recreated.
            guard try finish(root, files) else { throw WorkspaceResetError.recoveryPending }
            throw error
        }
        guard try finish(root, files) else { throw WorkspaceResetError.recoveryPending }
    }

    /// Run before normal Markdown undo or migration, including on cold start.
    /// Renaming back and unlinking are individually safe to resume after a crash.
    static func recover(_ files: JournalMarkdownFiles) throws -> Bool {
        guard let root = try Directory(files.directory) else { return false }
        return try finish(root, files)
    }

    private static func finish(_ root: Directory, _ files: JournalMarkdownFiles) throws -> Bool {
        do { return try restoreOrClean(root, files) }
        catch { throw WorkspaceResetError.recoveryPending }
    }

    private static func restoreOrClean(_ root: Directory, _ files: JournalMarkdownFiles) throws -> Bool {
        let rollback = try root.child(pending)
        let cleanup = try root.child(committed)
        guard let stage = rollback ?? cleanup else { return false }
        guard rollback == nil || cleanup == nil else { throw JournalMarkdownError.recovery }
        let names = try stage.names()
        for name in names {
            guard isMetadata(name) || isPage(name) || stagedMedia(name) != nil else {
                throw JournalMarkdownError.recovery
            }
            try stage.checkFile(name)
            if cleanup != nil, let item = stagedMedia(name),
               try !MediaOwnership.managed(item, in: stage, staged: true) {
                throw JournalMarkdownError.recovery
            }
        }
        if rollback != nil {
            let pages = try Directory(files.markdownDirectory)
            for name in names {
                if let item = stagedMedia(name) {
                    guard let media = try mediaDirectory(files) else { throw JournalMarkdownError.recovery }
                    try stage.move(name, to: media, as: item.filename)
                    continue
                }
                guard let target = isMetadata(name) ? root : pages else { throw JournalMarkdownError.recovery }
                try stage.move(name, to: target)
            }
        } else {
            for name in names {
                guard unlinkat(stage.fd, name, 0) == 0 else { throw failure() }
            }
        }
        let folder = rollback != nil ? pending : committed
        guard unlinkat(root.fd, folder, AT_REMOVEDIR) == 0 else { throw failure() }
        return true
    }

    private static func failure(_ code: Int32 = errno) -> Error {
        if code == ELOOP || code == ENOTDIR { return JournalMarkdownError.unsafePath }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    /// Pin directories throughout the transaction. All mutations use single,
    /// whitelisted path components relative to a descriptor, never a recursive delete.
    final class Directory {
        let fd: Int32

        init?(_ url: URL, create: Bool = false) throws {
            guard url.isFileURL, url.host?.isEmpty != false, url.path != "/",
                  !url.path.contains("\0"), !url.pathComponents.contains(".."),
                  !url.pathComponents.contains(".") else {
                throw JournalMarkdownError.unsafePath
            }
            // Darwin exposes these two system links to the application sandbox.
            var path = url.path
            if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { path = "/private" + path }
            let opened = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            if opened >= 0 { fd = opened; return }
            guard errno == ENOENT else { throw failure() }
            guard create else { return nil }
            let name = url.lastPathComponent
            guard !name.isEmpty, !name.contains("/"),
                  let parent = try Directory(url.deletingLastPathComponent()) else {
                throw JournalMarkdownError.unsafePath
            }
            guard mkdirat(parent.fd, name, 0o700) == 0 else { throw failure() }
            fd = openat(parent.fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { throw failure() }
        }

        private init(fd: Int32) { self.fd = fd }
        deinit { close(fd) }

        func child(_ name: String) throws -> Directory? {
            let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            if child >= 0 { return Directory(fd: child) }
            if errno == ENOENT { return nil }
            throw failure()
        }

        func names() throws -> [String] {
            let copy = dup(fd)
            guard copy >= 0 else { throw failure() }
            guard let stream = fdopendir(copy) else {
                let error = failure()
                close(copy)
                throw error
            }
            defer { closedir(stream) }
            var names = [String]()
            while true {
                errno = 0
                guard let item = readdir(stream)?.pointee else {
                    if errno != 0 { throw failure() }
                    return names
                }
                let name = withUnsafeBytes(of: item.d_name) {
                    String(decoding: $0.prefix(Int(item.d_namlen)), as: UTF8.self)
                }
                if name != "." && name != ".." { names.append(name) }
            }
        }

        func checkFile(_ name: String) throws {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure() }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                throw JournalMarkdownError.unsafePath
            }
        }

        func move(_ name: String, to other: Directory, as target: String? = nil) throws {
            guard renameatx_np(fd, name, other.fd, target ?? name, UInt32(RENAME_EXCL)) == 0 else {
                throw failure()
            }
        }
    }
}
