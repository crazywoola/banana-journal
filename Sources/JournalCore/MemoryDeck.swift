import Foundation

/// A session keeps only IDs. Always resolve the current letter in the live
/// catalog so a deleted entry or a superseded version cannot be read or quoted.
public struct MemoryDeck: Sendable {
    private let today: String
    private let order: [UUID]
    public private(set) var position = 0
    public var count: Int { order.count }
    public var current: UUID? { order.isEmpty ? nil : order[position] }

    public init(entries: [JournalEntry], today: String, previous: MemoryDeck? = nil) throws {
        self.today = today
        guard CalendarDay.date(today) != nil else { order = []; return }
        var anniversaries = [UUID]()
        var earlier = [UUID]()
        var sameDay = [UUID]()
        var unique = Set<UUID>()
        var lastValidDay = today
        for entry in entries where entry.deletedAt == nil && entry.day <= today {
            try Task.checkCancellation()
            guard !entry.media.isEmpty || entry.text.contains(where: { !$0.isWhitespace }) else { continue }
            if entry.day != lastValidDay {
                guard CalendarDay.date(entry.day) != nil else { continue }
                lastValidDay = entry.day
            }
            guard unique.insert(entry.id).inserted else { continue }
            if entry.day == today { sameDay.append(entry.id) }
            else if entry.day.suffix(5) == today.suffix(5) { anniversaries.append(entry.id) }
            else { earlier.append(entry.id) }
        }

        // A new journal can reply to today's writing. Once there are older
        // entries, reserve this space for the past, starting with anniversaries.
        var cards = anniversaries.isEmpty && earlier.isEmpty
            ? sameDay.shuffled() : anniversaries.shuffled() + earlier.shuffled()
        if let previous, previous.today == today, let current = previous.current {
            // Sync, starring and editing must not reshuffle a deck mid-read.
            var remaining = Set(cards)
            let retained = previous.order.filter { remaining.remove($0) != nil }
            cards = retained + cards.filter { remaining.contains($0) }
            position = cards.firstIndex(of: current) ?? min(previous.position, max(0, cards.count - 1))
        }
        order = cards
    }

    public mutating func advance() {
        if count > 1 { position = (position + 1) % count }
    }
}
