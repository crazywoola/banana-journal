import Foundation

/// One unchecked Markdown task. Line numbers are zero-based in the original entry.
public struct JournalTodo: Identifiable, Hashable, Sendable {
    public var id: Int { line }
    public let line: Int
    public let text: String
    public let day: String?
    public let time: String?

    public static func open(in text: String) -> [JournalTodo] {
        var result = [JournalTodo]()
        MarkdownPreview.scanOpenTasks(in: text) { task in
            let schedule = Schedule.find(for: task.body, in: text)
            let end = schedule?.inlineStart ?? task.body.endIndex
            result.append(Self(line: task.line,
                               text: task.body[..<end].trimmingCharacters(in: .whitespaces),
                               day: schedule?.day, time: schedule?.time))
            return false
        }
        return result
    }

    /// A second completion is harmless, even if the caller holds a stale checkbox state.
    public static func completing(in text: String, line: Int) -> String {
        guard let task = MarkdownPreview.openTask(in: text, at: line) else { return text }
        var copy = text
        copy.replaceSubrange(task.checkbox...task.checkbox, with: "x")
        return copy
    }

    /// Edit only recognized metadata. A nil day clears it. Invalid input leaves the note intact.
    public static func scheduling(in text: String, line: Int, day: String?, time: String?) -> String {
        guard let task = MarkdownPreview.openTask(in: text, at: line) else { return text }
        let body = task.body
        let schedule = Schedule.find(for: body, in: text)
        var copy = text
        guard let day else {
            if let schedule { copy.removeSubrange(schedule.removal) }
            return copy
        }
        guard let date = CalendarDay.date(day), time.map(Schedule.validTime) ?? true else { return text }
        if let schedule, schedule.day == day, schedule.time == time { return text }
        let weekday = Schedule.weekdays[CalendarDay.calendar.component(.weekday, from: date) - 1]
        let includeWeekday = schedule?.hasWeekday ?? true
        let value = day + (includeWeekday ? " " + weekday : "") + (time.map { " " + $0 } ?? "")
        if let schedule {
            copy.replaceSubrange(schedule.value, with: value)
        } else {
            // Insert before any trailing spaces that mark a Markdown hard break.
            let end = body.lastIndex(where: { !$0.isWhitespace }).map { body.index(after: $0) } ?? body.startIndex
            let space = text[text.index(before: end)].isWhitespace ? "" : " "
            copy.insert(contentsOf: space + "SCHEDULED: <" + value + ">", at: end)
        }
        return copy
    }

    /// Keep source ranges so changing a date preserves case, punctuation, indentation and line endings.
    private struct Schedule {
        static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let day: String
        let time: String?
        let hasWeekday: Bool
        let inlineStart: String.Index?
        let value: Range<String.Index>
        let removal: Range<String.Index>

        static func validTime(_ time: String) -> Bool {
            time.wholeMatch(of: #/(?:[01][0-9]|2[0-3]):[0-5][0-9]/#) != nil
        }

        static func find(for body: Substring, in text: String) -> Schedule? {
            if let inline = parse(body, in: text, following: nil) { return inline }
            guard body.endIndex < text.endIndex else { return nil }
            // Never scan a whole following paragraph or a neighboring task just to rule it out.
            let rest = text[text.index(after: body.endIndex)...].drop { $0 == " " || $0 == "\t" }
            guard let first = rest.first, first == "S" || first == "s" || first == "📅" else { return nil }
            return parse(rest.prefix(while: { !$0.isNewline }), in: text, following: body.endIndex)
        }

        /// Only accept complete suffixes and dedicated next lines. Never erase fragments
        /// of dates, malformed timestamps, links, or additional user-written prose.
        static func parse(_ source: Substring, in text: String, following: String.Index?) -> Schedule? {
            guard source.utf8.contains(UInt8(ascii: "-")) else { return nil }
            let pattern = #/(?:scheduled?:|📅)[ \t]*(<?)(([0-9]{4}-[0-9]{2}-[0-9]{2})(?:[ \t]+(Mon|Tue|Wed|Thu|Fri|Sat|Sun))?(?:[ \t]+([0-9]{2}:[0-9]{2}))?)(>?)[ \t]*$/#.ignoresCase()
            guard let match = source.firstMatch(of: pattern),
                  match.1.isEmpty == match.6.isEmpty,
                  match.4 == nil || !match.1.isEmpty else { return nil }
            let start = match.range.lowerBound
            let removal: Range<String.Index>
            if let previous = following {
                guard start == source.startIndex else { return nil }
                if source.endIndex < text.endIndex {
                    removal = text.index(after: previous)..<text.index(after: source.endIndex)
                } else {
                    removal = previous..<source.endIndex
                }
            } else if start == source.startIndex {
                removal = start..<match.6.endIndex
            } else {
                let delimiter = source.index(before: start)
                guard source[delimiter].isWhitespace else { return nil }
                removal = delimiter..<match.6.endIndex
            }
            let day = String(match.3)
            let time = match.5.map(String.init)
            guard CalendarDay.date(day) != nil, time.map(validTime) ?? true else { return nil }
            return Schedule(day: day, time: time, hasWeekday: match.4 != nil,
                            inlineStart: following == nil ? start : nil,
                            value: match.2.startIndex..<match.2.endIndex, removal: removal)
        }
    }
}
