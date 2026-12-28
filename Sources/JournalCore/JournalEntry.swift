import Foundation

/// A day belongs to the writer's calendar and stays put when the device changes time zone.
public struct JournalEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var day: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var text: String
    public var mood: String?
    // The optional storage keeps pre-media JSON readable without a schema
    // migration and leaves records with no attachments byte-compatible.
    private var attachments: [JournalMedia]?
    public var media: [JournalMedia] {
        get { attachments ?? [] }
        set { attachments = newValue.isEmpty ? nil : newValue }
    }
    public var markdownWithMedia: String {
        JournalMarkdownCodec.markdown(text: text, media: media)
    }
    public var isStarred: Bool
    public var deletedAt: Date?
    public var sourceID: String?
    public var sourceHash: String?
    public var syncHistory: [String]? = nil

    private enum CodingKeys: String, CodingKey {
        case id, day, createdAt, modifiedAt, text, mood, isStarred, deletedAt, sourceID, sourceHash, syncHistory
        case attachments = "media"
    }

    public init(id: UUID = UUID(), day: String, createdAt: Date = Date(),
                modifiedAt: Date = Date(), text: String, mood: String? = nil,
                media: [JournalMedia] = [], isStarred: Bool = false, deletedAt: Date? = nil,
                sourceID: String? = nil, sourceHash: String? = nil) {
        self.id = id
        self.day = day
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.text = text
        self.mood = mood
        self.attachments = media.isEmpty ? nil : media
        self.isStarred = isStarred
        self.deletedAt = deletedAt
        self.sourceID = sourceID
        self.sourceHash = sourceHash
    }
}
