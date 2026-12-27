import Foundation

extension String {
    /// Ignore fenced examples (both Markdown fence styles) and inline code spans.
    var outsideCode: String {
        // Fast path for ordinary prose without backticks or tilde fences.
        guard utf8.contains(UInt8(ascii: "`")) || utf8.contains(UInt8(ascii: "~")) else { return self }
        var fence: (marker: Character, length: Int)?
        var lines: [String] = []
        for line in split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let content = line.drop(while: \.isWhitespace)
            if let open = fence {
                let run = content.prefix { $0 == open.marker }
                if run.count >= open.length && content.dropFirst(run.count).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                continue
            }
            if let marker = content.first, marker == "`" || marker == "~" {
                let run = content.prefix { $0 == marker }
                if run.count >= 3 {
                    fence = (marker, run.count)
                    continue
                }
            }

            var rest = line
            var visible = ""
            while let start = rest.firstIndex(of: "`") {
                visible += rest[..<start]
                let ticks = rest[start...].prefix { $0 == "`" }
                rest = rest[ticks.endIndex...]
                guard let end = rest.range(of: ticks) else {
                    visible += ticks
                    break
                }
                visible += " "
                rest = rest[end.upperBound...]
            }
            lines.append(visible + rest)
        }
        return lines.joined(separator: "\n")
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
