import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only the generated leaf name travels with an entry. Originals are never
/// embedded in the search index, JSON backups, or Markdown documents.
public struct JournalMedia: Codable, Hashable, Identifiable, Sendable {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "avif", "tif", "tiff", "bmp"
    ]
    public static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    public let filename: String
    public var id: String { filename }
    public var isVideo: Bool { Self.videoExtensions.contains(String(filename.dropFirst(37)).lowercased()) }

    public init?(filename: String) {
        let parts = filename.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].utf8.count == 36,
              let uuid = UUID(uuidString: String(parts[0])),
              uuid.uuidString == parts[0].uppercased(), parts[1].utf8.allSatisfy({ $0 < 128 }),
              Self.imageExtensions.contains(parts[1].lowercased()) || Self.videoExtensions.contains(parts[1].lowercased())
        else { return nil }
        self.filename = filename
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let item = try JournalMedia(filename: values.decode(String.self, forKey: .filename)) else {
            throw JournalError.invalid
        }
        self = item
    }

    public func url(in folder: URL) -> URL { folder.appendingPathComponent(filename, isDirectory: false) }

    public func existingURL(in folder: URL) throws -> URL {
        guard let directory = try WorkspaceReset.Directory(folder) else { throw CocoaError(.fileNoSuchFile) }
        try directory.checkFile(filename)
        return url(in: folder)
    }

    /// Used only for unpublished imports. Refuse links and never follow a
    /// substituted directory while deleting a single generated leaf.
    public func discard(in folder: URL) throws {
        guard let directory = try WorkspaceReset.Directory(folder),
              try MediaOwnership.managed(self, in: directory) else {
            throw JournalMarkdownError.unsafePath
        }
        guard unlinkat(directory.fd, filename, 0) == 0 else { throw Self.failure() }
    }

    /// The caller keeps security-scoped access to the picked file for this call.
    /// Copy in bounded chunks without decoding, recompressing or carrying across
    /// the user's filename, extended attributes or access permissions.
    public static func importFile(_ source: URL, into folder: URL) throws -> JournalMedia {
        try Task.checkCancellation()
        let ext = source.pathExtension.lowercased()
        guard let media = JournalMedia(filename: "\(UUID()).\(ext)") else { throw MediaError.unsupported }
        let input = open(try safePath(source), O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard input >= 0 else { throw failure() }
        let reader = FileHandle(fileDescriptor: input, closeOnDealloc: true)
        defer { try? reader.close() }
        var before = stat()
        guard fstat(input, &before) == 0 else { throw failure() }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1 else { throw JournalMarkdownError.unsafePath }
        guard before.st_size > 0, let first = try reader.read(upToCount: 1_048_576),
              media.accepts(first, extension: ext) else { throw MediaError.unsupported }

        let directory = try openDirectory(folder, create: true)
        defer { close(directory) }
        let staged = ".\(media.filename).import"
        let output = openat(directory, staged, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard output >= 0 else { throw failure() }
        let writer = FileHandle(fileDescriptor: output, closeOnDealloc: true)
        var published = false
        defer {
            try? writer.close()
            if !published { unlinkat(directory, staged, 0) }
        }

        var size: Int64 = 0
        var chunk: Data? = first
        while let bytes = chunk, !bytes.isEmpty {
            try Task.checkCancellation()
            size += Int64(bytes.count)
            guard size <= before.st_size else { throw MediaError.changed }
            try writer.write(contentsOf: bytes)
            chunk = try autoreleasepool { try reader.read(upToCount: 1_048_576) }
        }
        var after = stat()
        guard fstat(input, &after) == 0, before.st_size == size, after.st_size == size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw MediaError.changed }
        // Mark the descriptor we created while it is still private. A failed
        // marker write cannot expose an unmanaged file under its final name.
        try MediaOwnership.mark(media, file: output)
        try writer.synchronize()
        try writer.close()
        try Task.checkCancellation()
        guard renameatx_np(directory, staged, directory, media.filename, UInt32(RENAME_EXCL)) == 0 else {
            throw failure()
        }
        published = true
        return media
    }

    // Reject renamed executables, playlists and documents before storing them.
    // Only inspect the header here. Playback and image decoding stay in the UI.
    func accepts(_ data: Data, extension ext: String) -> Bool {
        if isVideo {
            guard data.count >= 16, data[4..<8].elementsEqual("ftyp".utf8) else { return false }
            let brand = String(decoding: data[8..<12], as: UTF8.self)
            return ["qt  ", "isom", "mp41", "mp42", "M4V ", "M4VH", "avc1", "MSNV", "dash"].contains(brand)
                || brand.hasPrefix("iso")
        }
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(image) as String?,
              let actual = UTType(type), actual.conforms(to: .image),
              let expected = UTType(filenameExtension: ext) else { return false }
        return actual.conforms(to: expected) || (["heic", "heif"].contains(ext) && actual.conforms(to: .heif))
    }

    private static func safePath(_ url: URL) throws -> String {
        guard url.isFileURL, url.host?.isEmpty != false, url.path != "/",
              !url.path.contains("\0"), !url.pathComponents.contains(".."), !url.pathComponents.contains(".") else {
            throw JournalMarkdownError.unsafePath
        }
        let path = url.path
        return path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
    }

    private static func openDirectory(_ folder: URL, create: Bool = false) throws -> Int32 {
        let path = try safePath(folder)
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY
        let directory = open(path, flags)
        if directory >= 0 { return directory }
        guard create && errno == ENOENT else { throw failure() }
        let parent = try openDirectory(folder.deletingLastPathComponent())
        defer { close(parent) }
        let name = folder.lastPathComponent
        guard mkdirat(parent, name, 0o700) == 0 || errno == EEXIST else { throw failure() }
        let created = openat(parent, name, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard created >= 0 else { throw failure() }
        return created
    }

    private static func failure(_ code: Int32 = errno) -> Error {
        if code == ELOOP || code == ENOTDIR { return JournalMarkdownError.unsafePath }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    private enum MediaError: LocalizedError {
        case unsupported, changed
        var errorDescription: String? {
            switch self {
            case .unsupported: "请选择有效的图片或 MOV、MP4、M4V 视频文件。"
            case .changed: "导入时原件发生了变化，请重新选择。"
            }
        }
    }
}
