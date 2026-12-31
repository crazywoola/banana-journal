import Foundation

/// A reviewed, immutable request plan. No identifiers, attachments or other
/// records are carried into the network layer.
public struct LongRecordPlan: Sendable {
    public static let maxSegments = 12
    public static let maxSegmentCharacters = 12_000
    static let maxSegmentBytes = 48 * 1024

    public let day: String
    public let characterCount: Int
    public let segments: [String]
    public var requestCount: Int { segments.count + (segments.count > 1 ? 1 : 0) }

    public init(entry: JournalEntry) throws {
        guard entry.deletedAt == nil, CalendarDay.date(entry.day) != nil else { throw JournalInsightError.invalid }
        let text = entry.text
        guard text.utf8.count <= Self.maxSegments * Self.maxSegmentBytes else { throw JournalInsightError.recordTooLong }
        guard text.contains(where: { !$0.isWhitespace }) else { throw JournalInsightError.invalid }
        day = entry.day
        // Offsets are extended grapheme boundaries. Slice the unmodified string,
        // including CRLF, indentation and every paragraph separator, exactly once.
        var boundaries = Array(text.indices.prefix(Self.maxSegments * Self.maxSegmentCharacters + 1))
        characterCount = boundaries.count
        guard characterCount <= Self.maxSegments * Self.maxSegmentCharacters else { throw JournalInsightError.recordTooLong }
        boundaries.append(text.endIndex)
        segments = try Self.split(text, at: boundaries)
    }

    private static func split(_ text: String, at boundaries: [String.Index]) throws -> [String] {
        let count = boundaries.count - 1
        func bytes(_ from: Int, _ to: Int) -> Int {
            text.utf8.distance(from: boundaries[from], to: boundaries[to])
        }
        var start = 0
        var parts = [String]()
        while start < count {
            guard parts.count < maxSegments else { throw JournalInsightError.recordTooLong }
            var end = min(start + maxSegmentCharacters, count)
            while bytes(start, end) > maxSegmentBytes { end -= 1 }
            guard end > start else { throw JournalInsightError.recordSplit }
            if end < count {
                // Prefer a paragraph to a line, and a line to a sentence. Don't
                // pay for another request just to get a nicer break. If the last
                // part would be tiny, give it enough context to stand alone.
                let left = max((count - start - 1) / maxSegmentCharacters,
                               (bytes(start, count) - 1) / maxSegmentBytes)
                let context = max(1, min(512, (end - start) / 5))
                let lower = max(start + context, count - left * maxSegmentCharacters)
                let upper = min(end, count - context)
                var line: Int?
                var sentence: Int?
                var space: Int?
                if lower <= upper, bytes(upper, count) <= left * maxSegmentBytes {
                    // For prose without any paragraph breaks, keep enough
                    // context on either side and avoid splitting Latin words.
                    let middle = max(lower, start + (end - start) / 2)
                    let balanced = min(upper, count - (end - start) / 5)
                    end = balanced >= lower && bytes(balanced, count) <= left * maxSegmentBytes ? balanced : upper
                    for cut in stride(from: upper, through: lower, by: -1) {
                        if bytes(cut, count) > left * maxSegmentBytes { break }
                        let previous = text[boundaries[cut - 1]]
                        if previous.isNewline {
                            if cut >= start + 2 && text[boundaries[cut - 2]].isNewline {
                                line = cut
                                break
                            }
                            if line == nil { line = cut }
                        } else if cut >= middle {
                            if sentence == nil && "。！？.!?；;".contains(previous) { sentence = cut }
                            if space == nil && previous.isWhitespace { space = cut }
                        }
                    }
                    end = line ?? sentence ?? space ?? end
                }
            }
            let part = String(text[boundaries[start]..<boundaries[end]])
            guard part.contains(where: { !$0.isWhitespace }) else { throw JournalInsightError.recordSplit }
            parts.append(part)
            start = end
        }
        return parts
    }
}
