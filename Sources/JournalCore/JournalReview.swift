import Foundation

public extension JournalEntry {
    var hasOpenTasks: Bool {
        guard text.contains("[ ]") else { return false }
        return MarkdownPreview.blocks(text).contains { block in
            if case .task(false) = block.kind { return true }
            return false
        }
    }

    /// A portable copy without internal IDs, sync history, drafts or deleted text.
    static func markdownExport(_ entries: [JournalEntry]) -> String {
        String(decoding: markdownExportData(entries), as: UTF8.self)
    }

    /// Append UTF-8 directly to the export buffer instead of building a second full-size string.
    static func markdownExportData(_ entries: [JournalEntry], progress: JournalProgress? = nil) -> Data {
        let valid = entries.filter { $0.deletedAt == nil }.sorted(by: newestFirst)
        let reporter = JournalProgressReporter(total: valid.count, progress: progress)
        var output = Data(capacity: valid.reduce(0) { $0 + $1.text.utf8.count + 16 })
        func append(_ section: String) {
            if !output.isEmpty { output.append(10); output.append(10) }
            output.append(contentsOf: section.utf8)
        }
        let calendar = CalendarDay.calendar
        var day: String?
        for (offset, entry) in valid.enumerated() {
            if day != entry.day {
                day = entry.day
                append("# " + entry.day)
            } else {
                append("---")
            }
            var meta = [String]()
            if entry.sourceID == nil {
                let time = calendar.dateComponents([.hour, .minute], from: entry.createdAt)
                meta.append(String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0))
            }
            if let mood = entry.mood { meta.append(mood) }
            if entry.isStarred { meta.append("★") }
            if !meta.isEmpty { append(meta.joined(separator: "  ")) }
            append(entry.text)
            reporter.completed(offset + 1)
        }
        output.append(10)
        reporter.finish()
        return output
    }
}

public struct WeekReview: Sendable {
    public struct Day: Sendable, Identifiable {
        public var id: String
        public let count: Int
    }
    public let days: [Day]
    public let topics: [String]
    public let total: Int
    public let pending: Int

    public init(entries: [JournalEntry], now: Date = Date()) {
        let keys = (-6...0).compactMap { CalendarDay.calendar.date(byAdding: .day, value: $0, to: now) }.map(CalendarDay.key)
        let filter = Set(keys)
        let recent = entries.filter { $0.deletedAt == nil && filter.contains($0.day) }
        let groups = Dictionary(grouping: recent, by: \.day)
        days = keys.map { Day(id: $0, count: groups[$0]?.count ?? 0) }
        total = recent.count
        pending = recent.filter(\.hasOpenTasks).count
        var tags = [String: Int]()
        for entry in recent {
            for topic in entry.linkedTopics { tags[topic, default: 0] += 1 }
        }
        topics = Array(tags.keys.sorted {
            if tags[$0] != tags[$1] { return tags[$0, default: 0] > tags[$1, default: 0] }
            return $0 < $1
        }.prefix(4))
    }

    public var writingPrompt: String {
        var header = "## 一周回顾 #周记"
        if !topics.isEmpty {
            header += "\n\n" + topics.map { "[[" + $0 + "]]" }.joined(separator: "  ")
        }
        return header + "\n\n最想记住的一件事：\n\n我学到了什么：\n\n下周先做：\n- [ ] "
    }
}
