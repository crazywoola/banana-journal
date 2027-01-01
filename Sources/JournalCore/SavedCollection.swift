import Foundation

/// A named query, never a copy of the journal entries it currently matches.
public struct SavedCollection: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var keyword: String
    public var topic: String
    public var starred: Bool
    public var withMedia: Bool

    public init(id: UUID = UUID(), name: String = "", keyword: String = "", topic: String = "",
                starred: Bool = false, withMedia: Bool = false) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.topic = topic
        self.starred = starred
        self.withMedia = withMedia
    }

    public var normalized: Self {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        result.topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.topic.hasPrefix("[["), result.topic.hasSuffix("]]") {
            result.topic = String(result.topic.dropFirst(2).dropLast(2))
        } else if result.topic.first == "#" || result.topic.first == "＃" {
            result.topic.removeFirst()
        }
        result.topic = result.topic.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    public var hasRules: Bool { starred || withMedia || !keyword.isEmpty || !topic.isEmpty }

    // Callers use the same SQLite results and topic catalog as the main feed.
    public func includes(_ entry: JournalEntry, keywordMatches: Set<UUID>?,
                         hasTopic: (String, UUID) -> Bool) -> Bool {
        entry.deletedAt == nil && (!starred || entry.isStarred) && (!withMedia || !entry.media.isEmpty)
            && (keyword.isEmpty || keywordMatches?.contains(entry.id) == true)
            && (topic.isEmpty || hasTopic(topic, entry.id))
    }

    public static let capacity = 100
    public static let nameLimit = 32
    public static let termLimit = 200

    public var isValid: Bool {
        !name.isEmpty && hasRules && name.count <= Self.nameLimit && keyword.count <= Self.termLimit
            && topic.count <= Self.termLimit && self == normalized
    }
}

public enum CollectionShelf {
    private struct File: Codable {
        let version: Int
        let collections: [SavedCollection]
    }

    private static let byteLimit = 256 * 1024

    private static func validate(_ items: [SavedCollection]) throws {
        guard items.count <= SavedCollection.capacity, items.allSatisfy(\.isValid),
              Set(items.map(\.id)).count == items.count,
              Set(items.map { $0.name.lowercased() }).count == items.count else { throw JournalError.invalid }
    }

    public static func read(at file: URL) throws -> [SavedCollection] {
        guard file.lastPathComponent == "SavedCollections.json" else { throw JournalMarkdownError.unsafePath }
        guard let parent = try WorkspaceReset.Directory(file.deletingLastPathComponent()),
              try JournalMarkdownFiles.exists(file) else { return [] }
        try parent.checkFile(file.lastPathComponent)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: byteLimit + 1), data.count <= byteLimit else {
            throw JournalError.invalid
        }
        let stored = try JSONDecoder().decode(File.self, from: data)
        guard stored.version == 1 else { throw JournalError.incompatible }
        try validate(stored.collections)
        return stored.collections
    }

    /// Compare the saved list again before replacing it. Never silently overwrite an
    /// unreadable, newer-format or externally changed file with an empty shelf.
    public static func save(_ items: [SavedCollection], replacing previous: [SavedCollection], at file: URL) throws {
        try validate(items)
        guard file.lastPathComponent == "SavedCollections.json",
              try WorkspaceReset.Directory(file.deletingLastPathComponent(), create: true) != nil else {
            throw JournalMarkdownError.unsafePath
        }
        let data = try JSONEncoder().encode(File(version: 1, collections: items))
        guard data.count <= byteLimit else { throw JournalError.invalid }
        guard try read(at: file) == previous else { throw JournalMarkdownError.changed }
        try JournalMarkdownFiles.write(data, to: file)
    }
}
