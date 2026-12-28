import Foundation
import JournalCore

enum SyncMode: String {
    case local = "仅本机"
    case folder = "iCloud 云盘"
}

enum SyncAccess {
    enum LocationError: LocalizedError {
        case outsideDrive
        var errorDescription: String? { "请选择 iCloud 云盘中的私人文件夹。请先在系统设置中开启 iCloud 云盘。" }
    }

    private static func requireCloudDrive(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true,
              info.isUbiquitousItem == true || FileManager.default.isUbiquitousItem(at: url)
        else { throw LocationError.outsideDrive }
    }

    static func createLibrary(in parent: URL) throws -> URL {
        try requireCloudDrive(parent)
        let root = parent.appendingPathComponent("蕉记", isDirectory: true)
        if !FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        }
        return root
    }

    static func bookmark(_ url: URL) throws -> Data {
        try requireCloudDrive(url)
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func validatedBookmark(_ previous: Data) throws -> Data {
        try withFolder(previous) { _, refreshed in refreshed ?? previous }
    }

    static func exchange(_ entries: [JournalEntry], bookmark: Data, useChild: Bool,
                         mediaDirectory: URL) throws -> (FolderSyncResult, Data?) {
        try withFolder(bookmark) { url, refreshed in
            let library = useChild ? url.appendingPathComponent("蕉记", isDirectory: true) : url
            // Never recreate a moved root or follow a link on a later sync.
            return (try FolderSync.exchange(entries, in: library, mediaDirectory: mediaDirectory), refreshed)
        }
    }

    static func withFolder<T>(_ bookmark: Data, _ operation: (URL, Data?) throws -> T) throws -> T {
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        return try access(url) {
            try requireCloudDrive(url)
            let refreshed = stale ? try Self.bookmark(url) : nil
            return try operation(url, refreshed)
        }
    }

    static func access<T>(_ url: URL, operation: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try operation()
    }
}
