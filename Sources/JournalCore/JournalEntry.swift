import Foundation

/// A day belongs to the writer's calendar and stays put when the device changes time zone.
public struct JournalEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var day: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var text: String
    public var mood: String?
    public var isStarred: Bool
    public var deletedAt: Date?
    public var sourceID: String?
    public var sourceHash: String?
    public var syncHistory: [String]? = nil

    public init(id: UUID = UUID(), day: String, createdAt: Date = Date(),
                modifiedAt: Date = Date(), text: String, mood: String? = nil,
                isStarred: Bool = false, deletedAt: Date? = nil,
                sourceID: String? = nil, sourceHash: String? = nil) {
        self.id = id
        self.day = day
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.text = text
        self.mood = mood
        self.isStarred = isStarred
        self.deletedAt = deletedAt
        self.sourceID = sourceID
        self.sourceHash = sourceHash
    }
}
