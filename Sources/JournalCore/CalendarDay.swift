import Foundation

public enum CalendarDay {
    public static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .autoupdatingCurrent
        value.firstWeekday = 2
        return value
    }

    public static func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    public static func date(_ key: String) -> Date? {
        let pieces = key.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, pieces[0].count == 4, pieces[1].count == 2, pieces[2].count == 2,
              let year = Int(pieces[0]), (1...9999).contains(year),
              let month = Int(pieces[1]), (1...12).contains(month),
              let day = Int(pieces[2]), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              Self.key(date) == key else { return nil }
        return date
    }

    public static func monthGrid(containing date: Date, includeAdjacentDays: Bool = false) -> [Date?] {
        let cal = calendar
        guard let start = cal.dateInterval(of: .month, for: date)?.start,
              let range = cal.range(of: .day, in: .month, for: start) else { return [] }
        let offset = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        if includeAdjacentDays {
            // A stable six-week grid keeps the controls below a picker in place.
            return (0..<42).map { index in
                guard let day = cal.date(byAdding: .day, value: index - offset, to: start),
                      cal.component(.era, from: day) == 1, cal.component(.year, from: day) <= 9999 else { return nil }
                return day
            }
        }
        var days: [Date?] = Array(repeating: nil, count: offset)
        days += range.map { cal.date(byAdding: .day, value: $0 - 1, to: start) }
        return days
    }
}

extension JournalEntry {
    public var tags: [String] {
        TagLibrary.tags(in: text)
    }

    public static func newestFirst(_ lhs: JournalEntry, _ rhs: JournalEntry) -> Bool {
        if lhs.day != rhs.day { return lhs.day > rhs.day }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        return lhs.id.uuidString > rhs.id.uuidString
    }
}
