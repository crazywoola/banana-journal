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
    private var attachments: [JournalMedia]?
    public var media: [JournalMedia] {
        get { attachments ?? [] }
        set { attachments = newValue.isEmpty ? nil : newValue }
    }
    private enum CodingKeys: String, CodingKey {
        case text, mood, day, id, edit
        case attachments = "media"
    }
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
    public var mediaDirectory: URL {
        markdownDirectory.deletingLastPathComponent().appendingPathComponent("Media", isDirectory: true)
    }
    let markdown: JournalMarkdownStore
    public init(directory: URL, markdownDirectory: URL? = nil) {
        self.directory = directory
        self.markdownDirectory = markdownDirectory ?? directory.appendingPathComponent("Journals", isDirectory: true)
        markdown = JournalMarkdownStore(directory: directory, markdownDirectory: self.markdownDirectory)
    }

    private var draft: URL { directory.appendingPathComponent("Draft.json") }
    public var quickDraft: URL { directory.appendingPathComponent("QuickDraft.json") }
    private var draftMedia: URL { directory.appendingPathComponent("DraftMedia.json") }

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
              entries.allSatisfy({ $0.media.isEmpty || Set($0.media).count == $0.media.count }),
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

    // This private list is shared by the main, inline and menu bar drafts. Never
    // infer deletion rights from a draft's contents or the files in Media.
    private func readDraftMedia() throws -> [String: String] {
        guard let data = try JournalMarkdownFiles.read(draftMedia) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private func writeDraftMedia(_ values: [String: String]) throws {
        try JournalMarkdownFiles.write(JSONEncoder().encode(values), to: draftMedia)
    }

    public func unpublishedMedia() throws -> Set<JournalMedia> {
        try markdown.withDraftAccess {
            Set(try readDraftMedia().keys.compactMap(JournalMedia.init(filename:)))
        }
    }

    public func registerDraftMedia(_ items: [JournalMedia]) throws {
        try markdown.withDraftAccess {
            guard let folder = try WorkspaceReset.Directory(mediaDirectory) else { throw JournalError.invalid }
            var pending = try readDraftMedia()
            for item in items {
                guard pending[item.filename] == nil, let version = try folder.version(item.filename),
                      try MediaOwnership.managed(item, in: folder) else { throw JournalMarkdownError.changed }
                pending[item.filename] = version
            }
            try writeDraftMedia(pending)
        }
    }

    /// An original that entered a saved note may still be in a past version, a
    /// backup or another device's library after its last visible link disappears.
    public func publishDraftMedia(_ items: Set<JournalMedia>) throws {
        try markdown.withDraftAccess {
            var pending = try readDraftMedia()
            for item in items { pending.removeValue(forKey: item.filename) }
            try writeDraftMedia(pending)
        }
    }

    public func discardDraftMedia(_ item: JournalMedia) throws -> Bool {
        try markdown.withDraftAccess(discarding: item) {
            var pending = try readDraftMedia()
            guard let version = pending[item.filename] else { return false }
            // A failed draft write must not leave an on-disk draft pointing at
            // an original we just deleted. Unknown/damaged drafts fail closed.
            if let data = try JournalMarkdownFiles.read(draft) {
                let value = try JSONDecoder().decode(JournalDraft.self, from: data)
                if value.media.contains(item) || value.edit?.media.contains(item) == true { return false }
            }
            if let data = try JournalMarkdownFiles.read(quickDraft) {
                struct QuickReferences: Decodable { let media: [JournalMedia]? }
                if try JSONDecoder().decode(QuickReferences.self, from: data).media?.contains(item) == true {
                    return false
                }
            }
            guard let folder = try WorkspaceReset.Directory(mediaDirectory),
                  try folder.version(item.filename) == version else { throw JournalMarkdownError.changed }
            try item.discard(in: mediaDirectory)
            pending.removeValue(forKey: item.filename)
            try writeDraftMedia(pending)
            return true
        }
    }
}
