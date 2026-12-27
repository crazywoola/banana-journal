import Foundation

/// Delivered synchronously on the working thread. Dispatch UI updates to MainActor.
public typealias JournalProgress = @Sendable (_ completed: Int, _ total: Int) -> Void

/// Cap UI work for large libraries without querying the clock for every entry.
struct JournalProgressReporter {
    private let progress: JournalProgress?
    private let total: Int
    private let stride: Int

    init(total: Int, progress: JournalProgress?) {
        self.total = total
        self.progress = progress
        self.stride = max(1, (total + 99) / 100)
        if total > 0 { progress?(0, total) }
    }

    func completed(_ count: Int) {
        guard let progress, count < total, count.isMultiple(of: stride) else { return }
        progress(count, total)
    }

    /// Report completion only after the final commit has succeeded.
    func finish() { progress?(total, total) }
}

public struct JournalDraft: Codable, Equatable, Sendable {
    public var text = ""
    public var mood: String?
    public var day: String?
    public var id = UUID()
    /// Never synced. The saved item remains unchanged until the writer confirms.
    public var edit: JournalEntry?
    public init() {}
}

public enum JournalError: LocalizedError {
    case incompatible
    case invalid
    public var errorDescription: String? {
        switch self {
        case .incompatible: return "日记版本不兼容，请更新蕉记后重试。"
        case .invalid: return "日记文件校验失败，已保留原文件。"
        }
    }
}

public struct JournalDisk: Sendable {
    public let directory: URL
    public let markdownDirectory: URL
    let markdown: JournalMarkdownStore
    public init(directory: URL, markdownDirectory: URL? = nil) {
        self.directory = directory
        self.markdownDirectory = markdownDirectory ?? directory.appendingPathComponent("Journals", isDirectory: true)
        markdown = JournalMarkdownStore(directory: directory, markdownDirectory: self.markdownDirectory)
    }

    private var draft: URL { directory.appendingPathComponent("Draft.json") }

    private struct Archive: Codable {
        var version = 1
        let entries: [JournalEntry]
    }

    public static func encode(_ entries: [JournalEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Archive(entries: entries))
    }

    public static func decode(_ data: Data) throws -> [JournalEntry] {
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.version == 1 else { throw JournalError.incompatible }
        try validate(archive.entries)
        return archive.entries
    }

    static func validate(_ entries: [JournalEntry]) throws {
        guard Set(entries.map(\.id)).count == entries.count,
              Set(entries.map(\.day)).allSatisfy({ CalendarDay.date($0) != nil })
        else { throw JournalError.invalid }
    }

    public func load() throws -> [JournalEntry] {
        try markdown.load()
    }

    /// Counts changed Markdown dates. The callback must not re-enter the disk store.
    public func save(_ entries: [JournalEntry], progress: JournalProgress? = nil) throws {
        try markdown.save(entries, progress: progress)
    }

    public func loadDraft() throws -> JournalDraft {
        try markdown.withDraftAccess {
            guard let data = try JournalMarkdownFiles.read(draft) else { return JournalDraft() }
            let value = try JSONDecoder().decode(JournalDraft.self, from: data)
            if let day = value.day, CalendarDay.date(day) == nil { throw JournalError.invalid }
            return value
        }
    }

    public func preserveBrokenDraft() throws {
        try markdown.withDraftAccess {
            guard try JournalMarkdownFiles.exists(draft) else { throw JournalError.invalid }
            try FileManager.default.moveItem(at: draft, to: directory.appendingPathComponent("Draft.json.damaged-\(UUID())"))
        }
    }

    public func saveDraft(_ value: JournalDraft) throws {
        try markdown.withDraftAccess {
            try JournalMarkdownFiles.write(JSONEncoder().encode(value), to: draft)
        }
    }
}
