import Darwin
import Foundation

extension FolderSync {
    /// Restore selected entries from an extracted archive without modifying its files.
    /// Return versions of newly installed local originals only. If committing the
    /// journal fails, the caller can distinguish them from existing or edited files.
    @discardableResult
    public static func restoreMedia(for entries: [JournalEntry], from folder: URL,
                                    to localMedia: URL) throws -> [JournalMedia: String] {
        try FolderMedia(entries: entries, from: folder, to: localMedia).transfer()
    }

    /// Keep ownership on the local file only. A replacement with the same generated
    /// name must not become eligible for deletion just because it is in Media.
    public static func markManagedMedia(_ media: JournalMedia, in folder: URL) throws {
        guard let directory = try WorkspaceReset.Directory(folder) else { throw FolderSyncError.missingMedia }
        let file = try directory.reader(media.filename)
        defer { try? file.close() }
        try MediaOwnership.mark(media, file: file.fileDescriptor)
    }
}

enum MediaOwnership {
    private static let key = "com.crazywoola.BananaJournal.original"

    private static func value(_ item: JournalMedia, file: Int32) throws -> [UInt8] {
        var info = stat()
        guard fstat(file, &info) == 0 else { throw posixError() }
        let modified = info.st_mtimespec
        return Array("\(item.filename):\(info.st_ino):\(info.st_size):\(modified.tv_sec):\(modified.tv_nsec)".utf8)
    }

    static func mark(_ item: JournalMedia, file: Int32) throws {
        let bytes = try value(item, file: file)
        guard fsetxattr(file, key, bytes, bytes.count, 0, 0) == 0 else { throw posixError() }
    }

    static func managed(_ item: JournalMedia, in directory: WorkspaceReset.Directory,
                        staged: Bool = false) throws -> Bool {
        let file = try directory.reader(staged ? "media-" + item.filename : item.filename)
        defer { try? file.close() }
        return try managed(item, file: file.fileDescriptor)
    }

    static func managed(_ item: JournalMedia, file: Int32) throws -> Bool {
        let expected = try value(item, file: file)
        var bytes = [UInt8](repeating: 0, count: expected.count)
        let count = fgetxattr(file, key, &bytes, bytes.count, 0, 0)
        if count < 0 {
            // An index or draft may still reference a file replaced in Finder.
            // Its name alone never establishes ownership of the new bytes.
            if errno == ENOATTR || errno == ENOTSUP || errno == ERANGE { return false }
            throw posixError()
        }
        return count == expected.count && bytes == expected
    }
}

private func posixError(_ code: Int32 = errno) -> Error {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code))
}

extension WorkspaceReset.Directory {
    func reader(_ name: String) throws -> FileHandle {
        try checkFile(name)
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw posixError() }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            close(file)
            throw FolderSyncError.unsafePath
        }
        return FileHandle(fileDescriptor: file, closeOnDealloc: true)
    }

    func version(_ name: String) throws -> String? {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) < 0 {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw FolderSyncError.unsafePath }
        let m = info.st_mtimespec, c = info.st_ctimespec
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(m.tv_sec):\(m.tv_nsec):\(c.tv_sec):\(c.tv_nsec)"
    }
}

/// Only referenced, immutable originals participate. No directory mirror, no
/// removal when a record changes: trash and old .bak revisions can still use it.
struct FolderMedia {
    private typealias Directory = WorkspaceReset.Directory
    private struct Job {
        let item: JournalMedia
        let cloud: URL
        let localVersion: String?
        let cloudVersion: String?
    }
    private var jobs = [Job]()
    private var disk: Directory?
    private var remote: Directory?

    // Compare the actual bytes once. Polling then only checks inode, size and
    // nanosecond mtime/ctime, even for multi-gigabyte videos.
    private static let matching: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 16_384
        return cache
    }()

    init(entries: [JournalEntry], from folder: URL, to localMedia: URL?,
         localEntries: [JournalEntry]? = nil, previous: [JournalEntry] = []) throws {
        let items = Set(entries.lazy.flatMap(\.media))
        guard !items.isEmpty else { return }
        guard let localMedia else { throw FolderSyncError.missingMedia }
        let cloud = folder.appendingPathComponent("Media", isDirectory: true)
        let restoring = localEntries == nil
        if !restoring {
            _ = try FolderSync.subdirectory("Media", in: folder)
        }
        guard let remote = try Directory(cloud) else { throw FolderSyncError.missingMedia }
        guard let disk = try Directory(localMedia, create: true) else { throw FolderSyncError.unsafePath }
        var a = stat(), b = stat()
        guard fstat(disk.fd, &a) == 0, fstat(remote.fd, &b) == 0,
              a.st_dev != b.st_dev || a.st_ino != b.st_ino else { throw FolderSyncError.unsafePath }
        self.disk = disk
        self.remote = remote
        let canUpload = Set((localEntries ?? []).lazy.flatMap(\.media))
        let published = Set(previous.lazy.flatMap(\.media))
        var waiting = false
        for item in items.sorted(by: { $0.filename < $1.filename }) {
            try Task.checkCancellation()
            let name = item.filename
            let here = try disk.version(name)
            let there = try remote.version(name)
            let file = item.url(in: cloud)
            if let here, let there, Self.matching.object(forKey: "\(here):\(there)" as NSString) != nil {
                continue
            }
            let placeholder = ".\(name).icloud"
            let evicted = try remote.version(placeholder) != nil
            if try evicted || (there != nil && FolderSync.needsDownload(file)) {
                // A known evicted original need not be pulled back just for polling.
                if here != nil && published.contains(item) { continue }
                try FileManager.default.startDownloadingUbiquitousItem(at: evicted ? cloud.appendingPathComponent(placeholder) : file)
                waiting = true
                continue
            }
            // Never upload an unrelated local file just because a remote record
            // named it. Archive restore is strictly one-way.
            if there == nil && (here == nil || !canUpload.contains(item)) { throw FolderSyncError.missingMedia }
            jobs.append(Job(item: item, cloud: file, localVersion: here, cloudVersion: there))
        }
        guard !waiting else { throw FolderSyncError.pendingDownload }
    }

    @discardableResult
    func transfer() throws -> [JournalMedia: String] {
        guard let disk, let remote else { return [:] }
        // On an incomplete restore, roll back only files created by this call.
        // A changed file, a pre-existing local original or a shared backup must
        // never be removed. Complete cloud copies are safe to reuse on retry.
        var installed: [(JournalMedia, String)] = []
        var finished = false
        defer {
            if !finished {
                for (item, created) in installed {
                    guard (try? MediaOwnership.managed(item, in: disk)) == true,
                          (try? disk.version(item.filename)) == created else { continue }
                    unlinkat(disk.fd, item.filename, 0)
                }
            }
        }
        // Check conflicts first, then validate incoming media before sharing local originals.
        let pairs = jobs.filter { $0.localVersion != nil && $0.cloudVersion != nil }
        let downloads = jobs.filter { $0.localVersion == nil }
        let uploads = jobs.filter { $0.cloudVersion == nil }
        for job in pairs + downloads + uploads {
            try Task.checkCancellation()
            try FolderSync.coordinated(job.cloud, writing: job.cloudVersion == nil) { url in
                let name = job.item.filename
                guard try disk.version(name) == job.localVersion, try remote.version(name) == job.cloudVersion,
                      try remote.version(".\(name).icloud") == nil else { throw FolderSyncError.changed }
                if job.cloudVersion != nil, try FolderSync.needsDownload(url) { throw FolderSyncError.pendingDownload }
                let uploading = job.cloudVersion == nil
                let source = uploading ? disk : remote
                let target = uploading ? remote : disk
                try transfer(job.item, source: source, target: target,
                             compare: job.localVersion != nil && job.cloudVersion != nil, local: !uploading)
                guard let here = try disk.version(name), let there = try remote.version(name) else {
                    throw FolderSyncError.changed
                }
                if job.localVersion == nil { installed.append((job.item, here)) }
                Self.matching.setObject(true, forKey: "\(here):\(there)" as NSString)
            }
        }
        finished = true
        return Dictionary(uniqueKeysWithValues: installed)
    }

    private func transfer(_ item: JournalMedia, source: Directory, target: Directory,
                          compare: Bool, local: Bool) throws {
        let name = item.filename
        let before = try source.version(name)
        let other = try target.version(name)
        let reader = try source.reader(name)
        defer { try? reader.close() }
        // An external file can replace a former attachment without changing
        // its name. Check the actual descriptor before exporting any bytes.
        if !local, try !MediaOwnership.managed(item, file: reader.fileDescriptor) {
            throw FolderSyncError.unmanagedMedia
        }
        let temp = ".\(UUID()).transfer"
        let output: FileHandle
        if compare {
            output = try target.reader(name)
        } else {
            let fd = openat(target.fd, temp, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw posixError() }
            output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
        var cleanup = !compare
        defer {
            try? output.close()
            if cleanup { unlinkat(target.fd, temp, 0) }
        }
        var first = true
        while let bytes = try reader.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            if first {
                let ext = String(name.dropFirst(37)).lowercased()
                guard item.accepts(bytes, extension: ext) else { throw FolderSyncError.invalidMedia }
                first = false
            }
            if compare {
                guard try output.read(upToCount: bytes.count) == bytes else { throw FolderSyncError.mediaConflict }
            } else {
                try output.write(contentsOf: bytes)
            }
        }
        guard !first else { throw FolderSyncError.invalidMedia }
        guard try source.version(name) == before, try target.version(name) == other else { throw FolderSyncError.changed }
        if compare {
            guard try output.read(upToCount: 1)?.isEmpty != false else { throw FolderSyncError.mediaConflict }
        } else {
            if local { try MediaOwnership.mark(item, file: output.fileDescriptor) }
            try output.synchronize()
            try output.close()
            try target.move(temp, to: target, as: name)
            cleanup = false
        }
    }
}
