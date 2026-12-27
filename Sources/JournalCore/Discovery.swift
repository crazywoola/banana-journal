import Foundation

/// A local, read-only selection of records worth revisiting together.
public struct Discovery: Sendable {
    public struct Group: Identifiable, Sendable {
        public enum Kind: Int, Sendable { case topic, word, mood, timeline }
        public let kind: Kind
        public let title: String
        public let entries: [JournalEntry]
        public let spanDays: Int
        public var id: [UUID] { entries.map(\.id) }
    }

    public let groups: [Group]
    public let entryCount: Int

    /// Build inverted lists once. Work is proportional to the bounded text samples
    /// and sorting, even if every entry has the same topic.
    public init(entries: [JournalEntry]) throws {
        try Task.checkCancellation()
        var seen = Set<UUID>()
        let records = entries.filter {
            $0.deletedAt == nil && !$0.text.isEmpty && seen.insert($0.id).inserted
        }.sorted { JournalEntry.newestFirst($1, $0) }
        entryCount = records.count
        guard records.count > 1 else { groups = []; return }
        var lists = [Signal: [Int]]()
        for (index, entry) in records.enumerated() {
            try Task.checkCancellation()
            // The original, unabridged text stays available for reading and request review.
            let sample = String(entry.text.prefix(4096)).outsideCode
            let topics = JournalEntry(day: entry.day, text: sample).linkedTopics
            var names = Set<String>()
            for name in topics.prefix(16) where name.count <= 48 && names.insert(name).inserted {
                lists[Signal(kind: .topic, title: name), default: []].append(index)
            }
            let labels = Set(names.map { $0.lowercased() })
            for word in Self.terms(in: sample) where !labels.contains(word) {
                lists[Signal(kind: .word, title: word), default: []].append(index)
            }
            if let mood = entry.mood, !mood.isEmpty, mood.count <= 12 {
                lists[Signal(kind: .mood, title: mood), default: []].append(index)
            }
        }

        var choices = [Choice]()
        for (signal, positions) in lists where positions.count > 1 {
            try Task.checkCancellation()
            let first = positions[0], last = positions[positions.count - 1]
            // Keep generic prose such as "天气" in the background when it appears everywhere.
            if signal.kind == .word, positions.count > max(4, records.count / 2) { continue }
            let distinctDays = records[first].day != records[last].day
            let score = (distinctDays ? 6 : 0) + min(positions.count, 5)
            choices.append(Choice(signal: signal, positions: positions, score: score))
        }
        choices.sort {
            if $0.signal.kind != $1.signal.kind { return $0.signal.kind.rawValue < $1.signal.kind.rawValue }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.signal.title < $1.signal.title
        }

        var result = [Group]()
        var combinations = Set<[Int]>()
        func append(_ signal: Signal, _ positions: [Int]) {
            guard combinations.insert(positions).inserted,
                  let first = positions.first, let last = positions.last,
                  let from = CalendarDay.date(records[first].day),
                  let to = CalendarDay.date(records[last].day) else { return }
            let days = CalendarDay.calendar.dateComponents([.day], from: from, to: to).day ?? 0
            result.append(Group(kind: signal.kind, title: signal.title,
                                entries: positions.map { records[$0] }, spanDays: days))
        }
        for choice in choices {
            try Task.checkCancellation()
            let indices = choice.positions
            let sample = indices.count <= 3 ? indices : [indices[0], indices[indices.count / 2], indices[indices.count - 1]]
            append(choice.signal, sample)
            if result.count == 24 { break }
        }

        // When nothing overlaps, offer a truthful time comparison, without implying similarity.
        if result.count < 2 {
            let last = records.count - 1
            let title = records[0].day == records[last].day ? "同一天的两次记录" : "最早和最近的记录"
            append(Signal(kind: .timeline, title: title), [0, last])
            if result.count < 2 && last >= 2 {
                append(Signal(kind: .timeline, title: "最近两条记录"), [last - 1, last])
            }
        }
        groups = result
    }

    /// At least one new group per turn, without computing the index again.
    public func page(_ turn: Int) -> [Group] {
        guard !groups.isEmpty else { return [] }
        let width = groups.count > 2 ? 2 : 1
        let start = max(0, turn) % groups.count * width
        return (0..<width).map { groups[(start + $0) % groups.count] }
    }

    private struct Signal: Hashable {
        let kind: Group.Kind
        let title: String
    }

    private struct Choice {
        let signal: Signal
        let positions: [Int]
        let score: Int
    }

    private static let stopWords: Set<String> = [
        "今天", "昨天", "明天", "最近", "早上", "晚上", "下午", "之前", "之后", "一直", "这个", "那个",
        "一个", "一次", "一些", "然后", "还是", "现在", "自己", "我们", "他们", "已经", "是否", "这样",
        "没有", "觉得", "感觉", "因为", "所以", "但是", "可以", "应该", "需要", "时候", "什么", "真的",
        "有点", "不是", "完成", "开始", "记录", "继续", "终于", "如何", "问题", "发现", "看看", "很多",
        "the", "for", "and", "from", "this", "that", "with", "was", "have", "had", "has", "are", "will",
        "about", "today", "yesterday", "tomorrow", "just", "todo", "done", "now", "https", "http", "www", "com"
    ]

    private static func terms(in text: String) -> Set<String> {
        var terms = Set<String>()
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { token, _, _, stop in
            guard let word = token?.lowercased(), (2...24).contains(word.count),
                  word.allSatisfy(\.isLetter), !stopWords.contains(word) else { return }
            if word.count < 3 && word.first?.isASCII == true { return }
            terms.insert(word)
            if terms.count >= 24 { stop = true }
        }
        return terms
    }
}
