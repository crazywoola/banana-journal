import CryptoKit
import Foundation

public enum JournalMarkdownError: LocalizedError {
    case changed
    case missing(String)
    case mediaFooter(String)
    case unsafePath
    case recovery

    public var errorDescription: String? {
        switch self {
        case .changed: "日记文件已在外部更改，未覆盖文件。请重新载入后再保存。"
        case let .missing(day): "\(day).md 或其中的记录标记缺失。请先恢复该文件或标记。"
        case let .mediaFooter(day): "\(day).md 中的附件链接不完整，已保留原件和索引。请修复 bj-media 下的链接后重新载入。"
        case .unsafePath: "日记目录或文件包含链接或不是普通文件。已暂停操作。"
        case .recovery: "日记写入中断，磁盘内容又发生了变化。已保留恢复文件，请先备份日记目录。"
        }
    }
}

/// Metadata and the temporary undo log are private. Only dated Markdown files
/// live in the directory visible to the writer.
struct JournalMarkdownFiles {
    let directory: URL
    let markdownDirectory: URL
    var index: URL { directory.appendingPathComponent("JournalIndex.json") }
    var legacy: URL { directory.appendingPathComponent("Journal.json") }
    private var undo: URL { directory.appendingPathComponent("JournalUndo.json") }
    func page(_ day: String) -> URL { markdownDirectory.appendingPathComponent(day + ".md") }

    static func digest(_ bytes: Data) -> String {
        Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    private static func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
        guard url.isFileURL else { throw JournalMarkdownError.unsafePath }
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return nil }
    }

    static func ensureDirectory(_ url: URL) throws {
        if try attributes(url) == nil {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        guard try attributes(url)?[.type] as? FileAttributeType == .typeDirectory else {
            throw JournalMarkdownError.unsafePath
        }
    }

    // Use lstat-style attributes, including for a dangling link.
    static func exists(_ url: URL) throws -> Bool {
        guard let values = try attributes(url) else { return false }
        guard values[.type] as? FileAttributeType == .typeRegular,
              (values[.referenceCount] as? Int ?? 1) == 1 else { throw JournalMarkdownError.unsafePath }
        return true
    }

    static func read(_ url: URL) throws -> Data? {
        guard try exists(url) else { return nil }
        return try Data(contentsOf: url)
    }

    static func write(_ data: Data, to url: URL) throws {
        _ = try exists(url)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    struct Change {
        let day: String
        let expected: String?
        let data: Data?
    }

    private struct Undo: Codable {
        struct Page: Codable {
            let day: String
            let before: Data?
            let afterHash: String?
        }
        let oldIndex: String?
        let newIndex: String
        let pages: [Page]
    }

    /// The atomic index replacement commits the transaction. If the app exits
    /// before that step, the previous versions of only the touched pages survive.
    func apply(_ changes: [Change], newIndex: Data, replacing oldIndex: String?,
               progress: JournalProgress? = nil) throws {
        let reporter = JournalProgressReporter(total: changes.count, progress: progress)
        if changes.isEmpty {
            try commit(newIndex, replacing: oldIndex)
            reporter.finish()
            return
        }
        guard try Self.read(index).map(Self.digest) == oldIndex else { throw JournalMarkdownError.changed }
        let pages = try changes.map { change in
            let current = try Self.read(page(change.day))
            guard current.map(Self.digest) == change.expected else { throw JournalMarkdownError.changed }
            return Undo.Page(day: change.day, before: current, afterHash: change.data.map(Self.digest))
        }
        let log = Undo(oldIndex: oldIndex, newIndex: Self.digest(newIndex), pages: pages)
        try Self.write(JSONEncoder().encode(log), to: undo)
        do {
            for (offset, change) in changes.enumerated() {
                try replace(change.day, with: change.data, expected: change.expected)
                reporter.completed(offset + 1)
            }
            try commit(newIndex, replacing: oldIndex)
        } catch {
            try recover()
            throw error
        }
        // If cleanup fails, recovery recognizes the committed index next time.
        try? FileManager.default.removeItem(at: undo)
        reporter.finish()
    }

    /// A restore can replace the private index while a batch is writing its
    /// pages. Verify the preflight revision again at the actual commit point.
    private func commit(_ data: Data, replacing expected: String?) throws {
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: index, options: .forReplacing,
                                       error: &coordinationError) { url in
            do {
                guard url.standardizedFileURL.path == index.standardizedFileURL.path,
                      try Self.read(url).map(Self.digest) == expected else { throw JournalMarkdownError.changed }
                try Self.write(data, to: url)
            } catch { failure = error }
        }
        if let error = coordinationError ?? failure { throw error }
    }

    func recover() throws {
        guard let bytes = try Self.read(undo) else { return }
        let log = try JSONDecoder().decode(Undo.self, from: bytes)
        let current = try Self.read(index).map(Self.digest)
        if current != log.newIndex {
            guard current == log.oldIndex else { throw JournalMarkdownError.recovery }
            for item in log.pages {
                guard CalendarDay.date(item.day) != nil else { throw JournalError.invalid }
                let actual = try Self.read(page(item.day)).map(Self.digest)
                if actual == item.before.map(Self.digest) { continue }
                guard actual == item.afterHash else { throw JournalMarkdownError.recovery }
                try replace(item.day, with: item.before, expected: actual)
            }
        }
        try FileManager.default.removeItem(at: undo)
    }

    /// Check inside the coordinated write as an external editor may have saved
    /// the page between the initial preflight and this particular replacement.
    private func replace(_ day: String, with data: Data?, expected: String?) throws {
        let target = page(day)
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: data == nil ? .forDeleting : [],
                                       error: &coordinationError) { url in
            do {
                try Self.ensureDirectory(markdownDirectory)
                guard url.standardizedFileURL.path == target.standardizedFileURL.path,
                      try Self.read(url).map(Self.digest) == expected else { throw JournalMarkdownError.changed }
                if let data { try Self.write(data, to: url) }
                else { try FileManager.default.removeItem(at: url) }
            } catch { failure = error }
        }
        if let error = coordinationError ?? failure { throw error }
    }
}
