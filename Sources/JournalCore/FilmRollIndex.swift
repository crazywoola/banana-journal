import Foundation

/// An attachment belongs to a journal day, even if the photo was taken or
/// imported much later. Never enumerate the media directory (which can also
/// contain unposted drafts), read EXIF, or throw away a missing file's place.
public struct FilmRollIndex: Sendable {
    public enum Filter: String, CaseIterable, Sendable {
        case all, photos, videos

        fileprivate func includes(_ item: JournalMedia) -> Bool {
            switch self {
            case .all: true
            case .photos: !item.isVideo
            case .videos: item.isVideo
            }
        }
    }

    public struct Frame: Sendable {
        public let entryID: UUID
        public let day: String
        public let media: JournalMedia
    }

    public struct Month: Identifiable, Sendable {
        public let id: String
        public fileprivate(set) var frames: [Frame]
    }

    public let months: [Month]

    public init(entries: [JournalEntry], filter: Filter = .all) throws {
        var illustrated: [JournalEntry] = []
        for entry in entries where entry.deletedAt == nil && !entry.media.isEmpty {
            try Task.checkCancellation()
            illustrated.append(entry)
        }
        var result: [Month] = []
        for entry in illustrated.sorted(by: JournalEntry.newestFirst) {
            try Task.checkCancellation()
            let month = String(entry.day.prefix(7))
            // Keep the original attachment order and every occurrence. Two
            // entries can legitimately use the same image with different text.
            for media in entry.media where filter.includes(media) {
                if result.last?.id != month { result.append(Month(id: month, frames: [])) }
                result[result.count - 1].frames.append(Frame(entryID: entry.id, day: entry.day, media: media))
            }
        }
        months = result
    }
}
