import Foundation

/// A read-only index of the dates on the Markdown files. Keep only the newest
/// entry ID per day so previews always resolve against the current journal.
public struct WritingAlmanacIndex: Sendable {
    public struct Day: Identifiable, Sendable {
        public let id: String
        public let number: Int
        public let count: Int
        public let latestID: UUID?
    }

    public struct Month: Identifiable, Sendable {
        public let id: Int
        public let offset: Int
        public let days: [Day]
        public var writtenDays: Int { days.lazy.filter { $0.count > 0 }.count }
        public var entries: Int { days.reduce(0) { $0 + $1.count } }

        public func preferredDay(_ choice: String?, today: String) -> Day? {
            days.first { $0.id == choice } ?? days.last { $0.count > 0 } ??
                days.first { $0.id == today } ?? days.first
        }
    }

    public struct Year: Sendable {
        public let number: Int
        public let months: [Month]
        public var writtenDays: Int { months.reduce(0) { $0 + $1.writtenDays } }
        public var entries: Int { months.reduce(0) { $0 + $1.entries } }

        public func preferredMonth(_ choice: String?, today: String) -> Month? {
            months.first { $0.days.contains { $0.id == choice } } ??
                months.last { $0.entries > 0 } ??
                months.first { $0.days.contains { $0.id == today } } ?? months.first
        }
    }

    public let years: [Int]
    public private(set) var year: Year
    private let counts: [String: Int]
    private let latest: [String: UUID]

    public init(entries: [JournalEntry], today: String, selectedDay: String? = nil) throws {
        var totals = [String: Int]()
        var newest = [String: Int]()
        let current = Int(today.prefix(4)) ?? CalendarDay.calendar.component(.year, from: Date())
        var available: Set<Int> = [current]
        for (i, entry) in entries.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            guard entry.deletedAt == nil else { continue }
            let key = entry.day
            if let prior = newest[key] {
                if JournalEntry.newestFirst(entry, entries[prior]) { newest[key] = i }
            } else {
                guard let number = Int(key.prefix(4)), CalendarDay.date(key) != nil else { continue }
                available.insert(number)
                newest[key] = i
            }
            totals[key, default: 0] += 1
        }
        counts = totals
        let ids = newest.mapValues { entries[$0].id }
        latest = ids
        years = available.sorted()
        // On the first visit after New Year's Day, show the last written day
        // even when the new year has no entries yet.
        let preferred = selectedDay.flatMap { Int($0.prefix(4)) }.flatMap { available.contains($0) ? $0 : nil }
        let number = preferred ?? totals.keys.max().flatMap { Int($0.prefix(4)) } ?? current
        year = Self.grid(number, counts: totals, latest: ids)
    }

    public mutating func show(_ number: Int) {
        guard number != year.number, years.contains(number) else { return }
        year = Self.grid(number, counts: counts, latest: latest)
    }

    // Only construct the 12 months being displayed, independent of the size
    // of the archive. Align each miniature with the journal's Monday-first grid.
    private static func grid(_ year: Int, counts: [String: Int], latest: [String: UUID]) -> Year {
        let months = (1...12).compactMap { number -> Month? in
            guard let date = CalendarDay.date(String(format: "%04d-%02d-01", year, number)) else { return nil }
            let grid = CalendarDay.monthGrid(containing: date)
            let offset = grid.prefix(while: { $0 == nil }).count
            let days = grid.compactMap { date -> Day? in
                guard let date else { return nil }
                let key = CalendarDay.key(date)
                return Day(id: key, number: CalendarDay.calendar.component(.day, from: date),
                           count: counts[key, default: 0], latestID: latest[key])
            }
            return Month(id: number, offset: offset, days: days)
        }
        return Year(number: year, months: months)
    }
}
