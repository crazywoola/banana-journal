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

    /// A local shortlist for review. Scores never stand in for real record counts.
    public struct Focus: Sendable {
        public let neighborhood: Neighborhood
        public let matches: [String: Int]
        public let entries: [JournalEntry]
        public let reasons: [UUID: [String]]
        /// Open separately for long-form editing. Never preselect a truncated copy.
        public let longEntry: JournalEntry?
    }

    public let topics: [Topic]
    public let defaultTopic: String?
    private let references: [String: Set<Int>]
    private let records: [[String]]
    private let snapshot: [JournalEntry]
    private let defaultFocus: String?
    private static let maxBreadth = 6

    // In units of 1/60, all splits from one to five give exact integer
    // weights. Ties stay deterministic regardless of Set traversal order.
    private static func voteWeight(_ count: Int) -> Int {
        (2...maxBreadth).contains(count) ? 60 / (count - 1) : 0
    }

    /// Index occurrences once. A long list of import tags must not create a quadratic edge table.
    public init(entries: [JournalEntry]) {
        var index: [String: Set<Int>] = [:]
        var records = [[String]](repeating: [], count: entries.count)
        var connected = Set<String>()
        var paired = [String: Int]()
        for (row, entry) in entries.enumerated() where entry.deletedAt == nil {
            let names = entry.linkedTopics
            guard !names.isEmpty else { continue }
            if names.count > 1 { connected.formUnion(names) }
            let weight = Self.voteWeight(names.count)
            for name in names {
                index[name, default: []].insert(row)
                if weight > 0 { paired[name, default: 0] += weight }
            }
            records[row] = names
        }
        snapshot = entries
        self.records = records
        references = index
        topics = index.map { Topic(id: $0.key, count: $0.value.count) }.sorted(by: Self.ordered)
        defaultTopic = topics.first { connected.contains($0.id) }?.id ?? topics.first?.id
        // A ubiquitous standalone tag needn't displace a well-connected theme.
        func strength(_ topic: Topic) -> Double {
            Double(paired[topic.id, default: 0]) / sqrt(Double(topic.count))
        }
        defaultFocus = topics.max { strength($0) < strength($1) }?.id
    }

    private static func ordered(_ a: Topic, _ b: Topic) -> Bool {
        a.count != b.count ? a.count > b.count : a.id < b.id
    }

    /// Focus on direct evidence. A record with five neighbors gives each one
    /// fifth of a vote. Larger imported indexes stay searchable but do not vote.
    /// Caps bound both the diagram and what can be proposed for an AI request.
    public func focus(around topic: String? = nil, neighborLimit: Int = 4,
                      entryLimit: Int = 3) throws -> Focus {
        try Task.checkCancellation()
        guard let topic = topic ?? defaultFocus, let hits = references[topic] else {
            return Focus(neighborhood: Neighborhood(nodes: [], edges: []), matches: [:],
                         entries: [], reasons: [:], longEntry: nil)
        }
        var votes = [String: (weight: Int, support: Int)]()
        for row in hits {
            try Task.checkCancellation()
            let names = records[row]
            let weight = Self.voteWeight(names.count)
            guard weight > 0 else { continue }
            for name in names where name != topic {
                votes[name, default: (0, 0)].weight += weight
                votes[name, default: (0, 0)].support += 1
            }
        }

        let limit = min(4, max(0, neighborLimit))
        var neighbors: [(topic: Topic, score: Double)] = []
        for (name, vote) in votes where limit > 0 {
            try Task.checkCancellation()
            guard let count = references[name]?.count else { continue }
            // Normalize for ubiquitous labels, then reward repeated observations
            // without discarding a single strong pairing in a small library.
            let cosine = Double(vote.weight) / 60 / sqrt(Double(hits.count) * Double(count))
            let score = cosine * Double(vote.support) / Double(vote.support + 1)
            let at = neighbors.firstIndex {
                score > $0.score || (score == $0.score && name < $0.topic.id)
            } ?? neighbors.count
            if at < limit {
                neighbors.insert((Topic(id: name, count: count), score), at: at)
                if neighbors.count > limit { neighbors.removeLast() }
            }
        }
        // Drop the weak tail rather than filling every available position.
        let peak = neighbors.first?.score ?? 0
        neighbors.removeAll { $0.score < peak * 0.55 }
        let nodes = [Topic(id: topic, count: hits.count)] + neighbors.map(\.topic)
        var matches = [String: Int]()
        var edges = [Edge]()
        for index in nodes.indices.dropFirst() {
            let name = nodes[index].id
            guard let other = references[name] else { continue }
            let count = hits.intersection(other).count
            matches[name] = count
            edges.append(Edge(from: 0, to: index, count: count))
        }
        let graph = Neighborhood(nodes: nodes, edges: edges)
        let evidence = try shortlist(hits: hits, neighbors: neighbors, limit: min(3, max(0, entryLimit)))
        return Focus(neighborhood: graph, matches: matches, entries: evidence.entries,
                     reasons: evidence.reasons, longEntry: evidence.longEntry)
    }

    private struct Evidence {
        var entries = [JournalEntry]()
        var reasons = [UUID: [String]]()
        var longEntry: JournalEntry?
    }

    private struct Candidate {
        let row: Int
        let reasons: [String]
        var score: Double

        func outranks(_ other: Candidate?, in snapshot: [JournalEntry]) -> Bool {
            guard let other else { return true }
            return score == other.score ? JournalEntry.newestFirst(snapshot[row], snapshot[other.row]) : score > other.score
        }
    }

    private func shortlist(hits: Set<Int>, neighbors: [(topic: Topic, score: Double)],
                           limit: Int) throws -> Evidence {
        var result = Evidence()
        guard limit > 0 else { return result }
        var candidates = [Candidate]()
        for row in hits {
            try Task.checkCancellation()
            let names = records[row]
            guard names.count <= Self.maxBreadth else { continue }
            // No unrelated fallback to the newest note or to a neighboring topic.
            // An isolated topic can still be reviewed through its own prose.
            let common = neighbors.filter { names.contains($0.topic.id) }
            if common.isEmpty && !(neighbors.isEmpty && names.count == 1) { continue }
            let relevance = (common.first?.score ?? 1) / (neighbors.first?.score ?? 1)
            let coverage = Double(max(1, common.count)) / Double(max(1, names.count - 1))
            guard relevance * coverage >= 0.5 else { continue }
            candidates.append(Candidate(row: row, reasons: common.map(\.topic.id), score: relevance * coverage))
        }
        var covered = Set<String>()
        var days = Set<String>()
        var bodies = Set<String>()
        // At most three linear passes over just this center's hits. Reweight
        // uncovered connections and days after each choice without sorting.
        var long: Candidate?
        for pass in 0..<limit {
            var best: (candidate: Candidate, body: String)?
            for var candidate in candidates {
                try Task.checkCancellation()
                let entry = snapshot[candidate.row]
                guard result.reasons[entry.id] == nil else { continue }
                let unseen = candidate.reasons.contains { !covered.contains($0) }
                candidate.score *= (unseen ? 1 : 0.65) * (days.contains(entry.day) ? 0.85 : 1)
                let preferred = candidate.outranks(best?.candidate, in: snapshot)
                let checkLong = pass == 0 && entry.text.utf8.count > JournalInsights.maxEntryCharacters
                    && candidate.outranks(long, in: snapshot)
                guard preferred || checkLong else { continue }
                do {
                    _ = try JournalInsights.preview([entry])
                } catch JournalInsightError.tooLong {
                    if checkLong && Self.bodyKey(entry.text) != nil { long = candidate }
                    continue
                } catch { continue }
                guard preferred, let body = Self.bodyKey(entry.text), !bodies.contains(body) else { continue }
                best = (candidate, body)
            }
            guard let best else { break }
            let chosen = snapshot[best.candidate.row]
            result.entries.append(chosen)
            result.reasons[chosen.id] = best.candidate.reasons
            covered.formUnion(best.candidate.reasons)
            days.insert(chosen.day)
            bodies.insert(best.body)
        }
        if let long, result.reasons[snapshot[long.row].id] == nil {
            result.longEntry = snapshot[long.row]
            result.reasons[snapshot[long.row].id] = long.reasons
        }
        return result
    }

    // Topic lists, aliases and code examples alone are not material for AI.
    // Compare normalized prose only. The review always shows the untouched entry.
    private static let labels = try! NSRegularExpression(
        pattern: #"\[\[[^\[\]\r\n]+\]\]|[#＃][\p{L}\p{N}_][\p{L}\p{N}\p{M}_\-/]*"#
    )

    /// A short, non-interactive caption. Strip a terminal tag cluster only
    /// after a complete sentence or a line break, never a link used as a noun.
    /// The selection and request always keep the unmodified journal text.
    public static func excerpt(_ source: String) -> String {
        let text = String(source.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = labels.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var end = text.endIndex
        var cutoff = end
        for item in matches.reversed() {
            guard let range = Range(item.range, in: text),
                  text[range.upperBound..<end].allSatisfy(\.isWhitespace) else { break }
            end = range.lowerBound
            let gap = text[..<end].reversed().prefix(while: \.isWhitespace)
            let last = text.index(end, offsetBy: -gap.count)
            if last > text.startIndex, gap.contains(where: \.isNewline) || "。！？.!?…".contains(text[text.index(before: last)]) {
                cutoff = last
            }
        }
        var display = String(text[..<cutoff])
        for item in matches.reversed() {
            guard let range = Range(item.range, in: text), range.upperBound <= cutoff,
                  text[range].hasPrefix("[["), let alias = text[range].dropFirst(2).dropLast(2).split(separator: "|").last,
                  let mapped = Range(item.range, in: display) else { continue }
            display.replaceSubrange(mapped, with: alias)
        }
        return display.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func bodyKey(_ text: String) -> String? {
        let visible = text.outsideCode
        let prose = labels.stringByReplacingMatches(in: visible, range: NSRange(visible.startIndex..., in: visible),
                                                    withTemplate: " ")
        guard prose.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return prose.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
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
