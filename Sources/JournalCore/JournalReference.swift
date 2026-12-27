import Foundation

/// A journal link stays ordinary Markdown. The relative path opens the daily
/// file in other editors. In the app the UUID resolves the exact entry even
/// if it has been edited or moved. Never treat user text as a filesystem URL.
public struct JournalReference: Identifiable, Hashable, Sendable {
    public let id: UUID

    public init(_ id: UUID) { self.id = id }

    public static func markdown(for entry: JournalEntry) -> String {
        let time = CalendarDay.calendar.dateComponents([.hour, .minute], from: entry.createdAt)
        let clock = String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
        return "[↗ \(entry.day) \(clock)](\(entry.day).md#bj-\(entry.id.uuidString))"
    }

    public static func target(for url: URL) -> UUID? {
        guard url.baseURL == nil else { return nil }
        return target(in: url.absoluteString)
    }

    private static func target(in value: String) -> UUID? {
        guard value.utf8.count == 53, value.dropFirst(10).hasPrefix(".md#bj-"),
              let id = UUID(uuidString: String(value.suffix(36))),
              CalendarDay.date(String(value.prefix(10))) != nil else { return nil }
        return id
    }

    private static let token = try! NSRegularExpression(
        pattern: #"(?<!!)\[[^\[\]\r\n]+\]\(([0-9]{4}-[0-9]{2}-[0-9]{2}\.md#bj-([0-9a-fA-F-]{36}))\)"#
    )

    /// Scan only entries that might contain links. Unlike rich previews,
    /// relationships must also work beyond the preview size limit.
    public static func targets(in text: String) -> [UUID] {
        var seen = Set<UUID>()
        return links(in: text).compactMap { seen.insert($0.id).inserted ? $0.id : nil }
    }

    /// Restore links between independent backup copies without rewriting code,
    /// labels, unrelated text or the originals. Both ends may be in a cycle.
    static func remapping(_ text: String, with ids: [UUID: UUID]) -> String {
        var output = ""
        var cursor = text.startIndex
        for link in links(in: text) {
            guard let replacement = ids[link.id] else { continue }
            output += text[cursor..<link.range.lowerBound]
            output += replacement.uuidString
            cursor = link.range.upperBound
        }
        guard cursor != text.startIndex else { return text }
        output += text[cursor...]
        return output
    }

    private static func links(in text: String) -> [(id: UUID, range: Range<String.Index>)] {
        guard text.utf8.contains(UInt8(ascii: "[")), text.contains(".md#bj-") else { return [] }
        var code = text.markdownCodeRanges[...]
        return token.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let matchRange = Range(match.range, in: text),
                  let url = Range(match.range(at: 1), in: text),
                  let fragment = Range(match.range(at: 2), in: text) else { return nil }
            while let span = code.first, span.upperBound <= matchRange.lowerBound { code = code.dropFirst() }
            guard code.first?.contains(matchRange.lowerBound) != true,
                  text[..<matchRange.lowerBound].reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2),
                  let id = target(in: String(text[url])) else { return nil }
            return (id, fragment)
        }
    }
}
