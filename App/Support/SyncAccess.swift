import Foundation
import JournalCore

enum SyncMode: String {
    case local = "仅本机"
    case folder = "iCloud 云盘"
}

enum SyncAccess {
    enum LocationError: LocalizedError {
        case outsideDrive, inaccessible

        var errorDescription: String? {
            switch self {
            case .outsideDrive: "无法确认 iCloud 位置。请从「iCloud 云盘」选择私人文件夹，等同步完成后再试。"
            case .inaccessible: "无法访问所选文件夹。请从「浏览」重新选择 iCloud 云盘中的日记库。"
            }
        }
    }

    private static let childName = "蕉记"

    private static func isCloudDirectory(_ url: URL) throws -> Bool {
        let info = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw LocationError.inaccessible }
        return info.isUbiquitousItem == true || FileManager.default.isUbiquitousItem(at: url)
    }

    // Some providers only report iCloud metadata below the selected directory.
    // Never infer cloud membership from a display name or a path prefix.
    static func requireCloudDrive(_ url: URL, useChild: Bool,
                                  isCloud: (URL) throws -> Bool = isCloudDirectory) throws {
        if try isCloud(url) { return }
        let root = useChild ? url.appendingPathComponent(childName, isDirectory: true) : url
        if useChild, try isCloud(root) { return }
        for name in ["Database", "Journals", "BananaJournal Sync"] {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            if (try? isCloud(directory)) == true { return }
        }
        throw LocationError.outsideDrive
    }

    static func connect(_ selection: URL, create: Bool) throws -> (bookmark: Data, useChild: Bool) {
        try access(selection) {
            do {
                let root = try FolderSync.libraryRoot(in: selection, create: create)
                let useChild = root.path != selection.path
                try requireCloudDrive(selection, useChild: useChild)
                let data = try bookmark(selection)
                if create, useChild, !FileManager.default.fileExists(atPath: root.path) {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
                }
                return (data, useChild)
            } catch let error as CocoaError where [.fileReadNoPermission, .fileWriteNoPermission].contains(error.code) {
                throw LocationError.inaccessible
            }
        }
    }

    private static func bookmark(_ url: URL) throws -> Data {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func validatedBookmark(_ previous: Data) throws -> Data {
        try withFolder(previous, useChild: false) { _, refreshed in refreshed ?? previous }
    }

    static func exchange(_ entries: [JournalEntry], bookmark: Data, useChild: Bool,
                         mediaDirectory: URL) throws -> (FolderSyncResult, Data?) {
        try withFolder(bookmark, useChild: useChild) { library, refreshed in
            // Never recreate a moved root or follow a link on a later sync.
            return (try FolderSync.exchange(entries, in: library, mediaDirectory: mediaDirectory), refreshed)
        }
    }

    static func withFolder<T>(_ bookmark: Data, useChild: Bool, _ operation: (URL, Data?) throws -> T) throws -> T {
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        return try access(url) {
            try requireCloudDrive(url, useChild: useChild)
            let refreshed = stale ? try Self.bookmark(url) : nil
            let root = useChild ? url.appendingPathComponent(childName, isDirectory: true) : url
            return try operation(root, refreshed)
        }
    }

    static func access<T>(_ url: URL, operation: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try operation()
    }
}
