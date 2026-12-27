import Foundation

extension String {
    /// One scanner for tag edits, graph links, references and suggestions.
    /// Return indices into the original text so edits don't shift around emoji
    /// or multiline code. An unmatched backtick is ordinary punctuation.
    var markdownCodeRanges: [Range<String.Index>] {
        guard utf8.contains(96) || utf8.contains(126) || utf8.contains(9) || contains("    ") else { return [] }
        var ranges = [Range<String.Index>]()
        var fence: (start: String.Index, marker: Substring)?
        var ticks: [(span: Substring, escaped: Bool)] = []

        func finishParagraph() {
            guard !ticks.isEmpty else { return }
            // Pair each run with the next run of exactly the same length. A
            // reverse pass avoids rescanning a long paragraph of mismatched runs.
            var next = [Int: Int]()
            var ends = [Int: Int]()
            for i in ticks.indices.reversed() {
                let length = ticks[i].span.count
                if !ticks[i].escaped { ends[i] = next[length] }
                next[length] = i
            }
            var i = 0
            while i < ticks.count {
                if let end = ends[i] {
                    ranges.append(ticks[i].span.startIndex..<ticks[end].span.endIndex)
                    i = end + 1
                } else { i += 1 }
            }
            ticks.removeAll(keepingCapacity: true)
        }

        for line in split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if let open = fence {
                if MarkdownPreview.closes(line, fence: open.marker) {
                    ranges.append(open.start..<line.endIndex)
                    fence = nil
                }
                continue
            }
            let content = line.drop(while: \.isWhitespace)
            if content.isEmpty { finishParagraph(); continue }
            if line.hasPrefix("    ") || line.hasPrefix("\t") {
                finishParagraph()
                ranges.append(line.startIndex..<line.endIndex)
                continue
            }
            if let mark = MarkdownPreview.openingFence(content) {
                finishParagraph()
                fence = (line.startIndex, mark)
                continue
            }
            var rest = line
            while let start = rest.firstIndex(of: "`") {
                let span = rest[start...].prefix { $0 == "`" }
                let slashes = rest[..<start].reversed().prefix { $0 == "\\" }
                ticks.append((span, !slashes.count.isMultiple(of: 2)))
                rest = rest[span.endIndex...]
            }
        }
        finishParagraph()
        if let fence { ranges.append(fence.start..<endIndex) }
        return ranges
    }

    var outsideCode: String {
        let hidden = markdownCodeRanges
        guard !hidden.isEmpty else { return self }
        var visible = ""
        var cursor = startIndex
        for range in hidden {
            visible += self[cursor..<range.lowerBound]
            visible += self[range].contains(where: \.isNewline) ? "\n" : " "
            cursor = range.upperBound
        }
        visible += self[cursor...]
        return visible
    }
}

extension JournalEntry {
    private static let linkPattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]|\r\n]+)(?:\|[^\[\]\r\n]*)?\]\]"#)

    /// A link with an alias contributes its target, once per entry.
    public var topics: [String] {
        guard text.utf8.contains(UInt8(ascii: "[")) else { return [] }
        let visible = text.outsideCode
        var seen = Set<String>()
        return Self.linkPattern.matches(in: visible, range: NSRange(visible.startIndex..., in: visible)).compactMap { match in
            guard let range = Range(match.range, in: visible),
                  let name = Range(match.range(at: 1), in: visible) else { return nil }
            let escapes = visible[..<range.lowerBound].reversed().prefix { $0 == "\\" }
            guard escapes.count.isMultiple(of: 2) else { return nil }
            let target = visible[name].trimmingCharacters(in: .whitespaces)
            return !target.isEmpty && seen.insert(target).inserted ? target : nil
        }
    }

    public var linkedTopics: [String] {
        let links = topics
        let names = tags
        if names.isEmpty { return links }
        if links.isEmpty { return names }
        let linkedNames = Set(links)
        return links + names.filter { !linkedNames.contains($0) }
    }
}

public struct TopicGraph: Sendable {
    public struct Topic: Identifiable, Equatable, Sendable {
        public let id: String
        public let count: Int
    }

    public struct Edge: Equatable, Sendable {
        public let from: Int
        public let to: Int
        public let count: Int
    }

    public struct Neighborhood: Equatable, Sendable {
        /// First node is the focal topic. Edges refer to positions in this array.
        public let nodes: [Topic]
        public let edges: [Edge]
    }

    public let topics: [Topic]
    public let defaultTopic: String?
    private let references: [String: Set<Int>]
    private let records: [[String]]

    /// Index occurrences once. A long list of import tags must not create a quadratic edge table.
    public init(entries: [JournalEntry]) {
        var index: [String: Set<Int>] = [:]
        var records = [[String]]()
        var connected = Set<String>()
        for entry in entries where entry.deletedAt == nil {
            let names = entry.linkedTopics
            guard !names.isEmpty else { continue }
            if names.count > 1 { connected.formUnion(names) }
            for name in names { index[name, default: []].insert(records.count) }
            records.append(names)
        }
        self.records = records
        references = index
        topics = index.map { Topic(id: $0.key, count: $0.value.count) }.sorted(by: Self.ordered)
        defaultTopic = topics.first { connected.contains($0.id) }?.id ?? topics.first?.id
    }

    private static func ordered(_ a: Topic, _ b: Topic) -> Bool {
        a.count != b.count ? a.count > b.count : a.id < b.id
    }

    /// Draw the strongest neighbors and any links amongst them, including on other days.
    public func neighborhood(around topic: String? = nil, limit: Int = 6) -> Neighborhood {
        guard let topic = topic ?? defaultTopic, let hits = references[topic] else {
            return Neighborhood(nodes: [], edges: [])
        }
        var related: [String: Int] = [:]
        for row in hits {
            for name in records[row] where name != topic {
                related[name, default: 0] += 1
            }
        }
        let candidates = related.keys.map { Topic(id: $0, count: references[$0]?.count ?? 0) }
        let neighbors = candidates.sorted {
            let a = related[$0.id, default: 0], b = related[$1.id, default: 0]
            return a != b ? a > b : Self.ordered($0, $1)
        }.prefix(max(0, limit))
        let nodes = [Topic(id: topic, count: hits.count)] + neighbors
        var edges: [Edge] = []
        for start in nodes.indices {
            for end in nodes.indices where end > start {
                guard let a = references[nodes[start].id], let b = references[nodes[end].id] else { continue }
                let count = a.intersection(b).count
                if count > 0 { edges.append(Edge(from: start, to: end, count: count)) }
            }
        }
        return Neighborhood(nodes: nodes, edges: edges)
    }
}
