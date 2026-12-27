import Foundation

/// One immutable library per review. Counts and edits refer to the same snapshot.
public struct TagLibrary: Sendable {
    public enum Order: Sendable { case frequency, name, hierarchy }
    public enum Scope: Sendable { case all, tags, links }
    public enum Action: Sendable { case removeTag, trash }
    public enum ChangeError: LocalizedError {
        case stale, unavailable

        public var errorDescription: String? {
            switch self {
            case .stale: "记录已更新，请重新确认要处理的范围。"
            case .unavailable: "没有可处理的记录。"
            }
        }
    }

    public struct Topic: Identifiable, Sendable {
        public let id: String
        public let count: Int
        public let tagged: Int
        public let linked: Int
        public let preview: String
    }

    public struct Group: Identifiable, Sendable {
        /// An empty name denotes the ungrouped list.
        public let id: String
        public let topics: [Topic]
    }

    private struct References: Sendable {
        var positions = [Int]()
        var tagged = 0
        var linked = 0
    }

    private let snapshot: [JournalEntry]
    private let references: [String: References]
    public let topics: [Topic]

    public init(entries: [JournalEntry]) {
        snapshot = entries
        var index = [String: References]()
        let live = entries.indices.filter { entries[$0].deletedAt == nil }
            .sorted { JournalEntry.newestFirst(entries[$0], entries[$1]) }
        for position in live {
            let entry = entries[position]
            let tags = Set(entry.tags)
            let links = Set(entry.topics)
            for name in tags.union(links) {
                index[name, default: References()].positions.append(position)
                if tags.contains(name) { index[name]?.tagged += 1 }
                if links.contains(name) { index[name]?.linked += 1 }
            }
        }
        references = index
        topics = index.compactMap { name, refs in
            guard let first = refs.positions.first else { return nil }
            let excerpt = entries[first].text.prefix(88).split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            return Topic(id: name, count: refs.positions.count, tagged: refs.tagged,
                         linked: refs.linked, preview: excerpt)
        }.sorted { lhs, rhs in
            lhs.count == rhs.count ? lhs.id < rhs.id : lhs.count > rhs.count
        }
    }

    public func groups(search: String = "", scope: Scope = .all, order: Order = .frequency) -> [Group] {
        var query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagsOnly = query.first == "#" || query.first == "＃"
        let linksOnly = query.hasPrefix("[[")
        if tagsOnly { query.removeFirst() }
        if linksOnly {
            query.removeFirst(2)
            if query.hasSuffix("]]") { query.removeLast(2) }
        }
        let visible = topics.filter {
            if (scope == .tags || tagsOnly) && $0.tagged == 0 { return false }
            if (scope == .links || linksOnly) && $0.linked == 0 { return false }
            return query.isEmpty || $0.id.localizedCaseInsensitiveContains(query)
        }
        guard !visible.isEmpty else { return [] }
        if order == .frequency { return [Group(id: "", topics: visible)] }
        let sorted = visible.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        guard order == .hierarchy else { return [Group(id: "", topics: sorted)] }

        let parents = Set(sorted.compactMap { topic -> String? in
            guard let slash = topic.id.firstIndex(of: "/"), slash != topic.id.startIndex else { return nil }
            return String(topic.id[..<slash])
        })
        let groups = Dictionary(grouping: sorted) { topic -> String in
            let root = String(topic.id.prefix { $0 != "/" })
            return parents.contains(root) ? root : ""
        }
        return groups.keys.sorted {
            if $0.isEmpty || $1.isEmpty { return !$0.isEmpty }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }.map { Group(id: $0, topics: groups[$0] ?? []) }
    }

    public func recent(_ name: String, limit: Int = 4) -> [JournalEntry] {
        (references[name]?.positions.prefix(max(0, limit)) ?? []).map { snapshot[$0] }
    }

    /// Return the whole library including existing tombstones, preserving record order and IDs.
    public func applying(_ action: Action, to name: String, current: [JournalEntry],
                         now: Date = Date()) throws -> [JournalEntry] {
        guard current == snapshot else { throw ChangeError.stale }
        guard let refs = references[name], action == .trash || refs.tagged > 0 else {
            throw ChangeError.unavailable
        }
        var result = current
        for index in refs.positions {
            try Task.checkCancellation()
            switch action {
            case .trash:
                result[index].deletedAt = now
            case .removeTag:
                let text = current[index].text
                let edited = Self.removing(name, from: text)
                guard edited != text else { continue } // A link alone must not change modifiedAt.
                result[index].text = edited
            }
            result[index].modifiedAt = now
        }
        return result
    }

    public static func tags(in text: String) -> [String] {
        var seen = Set<String>()
        return markers(in: text).compactMap { seen.insert($0.name).inserted ? $0.name : nil }
    }

    private static func removing(_ name: String, from text: String) -> String {
        var cursor = text.startIndex
        var output = ""
        for tag in markers(in: text) where tag.name == name {
            output += text[cursor..<tag.range.lowerBound]
            cursor = tag.range.upperBound
            let next = text[cursor...].first
            // Remove one redundant separator, never trim an entire Markdown line.
            if output.last?.isNewline != false && next == " " {
                text.formIndex(after: &cursor)
            } else if output.last == " " && next?.isWhitespace != false {
                output.removeLast()
            }
        }
        if cursor == text.startIndex { return text }
        output += text[cursor...]
        return output
    }

    // Compile once for a full-library pass. Stop a URL before a closing backtick,
    // and don't scan past another opening bracket in an unfinished link label.
    private static let tokenPattern = try! NSRegularExpression(
        pattern: #"\[\[[^\[\]\r\n]*\]\]|!?\[[^\[\]\r\n]*\]\([^\r\n)]*\)|(?i:https?://|www\.)[^\s\x60]+|\x60+|[#＃]([\p{L}\p{N}_][\p{L}\p{N}\p{M}_\-/]*)"#
    )

    /// Keep original string indices. A stripped copy cannot be used for edits around
    /// Unicode, CRLF, code samples, aliases, or repeated tags in the same sentence.
    private static func markers(in text: String) -> [(name: String, range: Range<String.Index>)] {
        guard text.utf8.contains(UInt8(ascii: "#")) || text.unicodeScalars.contains("＃") else { return [] }
        var result = [(String, Range<String.Index>)]()
        var fence: (Character, Int)?
        var code = 0
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let body = line.drop(while: \.isWhitespace)
            if let (marker, length) = fence {
                let run = body.prefix { $0 == marker }
                if run.count >= length && body[run.endIndex...].allSatisfy(\.isWhitespace) { fence = nil }
                continue
            }
            if body.isEmpty { code = 0; continue }
            if let marker = body.first, marker == "~" || marker == "\u{60}" {
                let length = body.prefix { $0 == marker }.count
                if length >= 3 {
                    fence = (marker, length)
                    code = 0
                    continue
                }
            }
            if line.hasPrefix("    ") || line.hasPrefix("\t") { continue }
            guard line.utf8.contains(UInt8(ascii: "#")) || line.utf8.contains(UInt8(ascii: "`")) ||
                    line.unicodeScalars.contains("＃") else { continue }
            // Bridge only this line to UTF-16. Resolve offsets against the original
            // Substring so edits keep the source indices, including after emoji.
            let lineRange = NSRange(location: 0, length: line.utf16.count)
            for match in tokenPattern.matches(in: String(line), range: lineRange) {
                guard let range = Range(match.range, in: line) else { continue }
                let token = text[range]
                let before = line[..<range.lowerBound]
                if token.first == "\u{60}" {
                    if code == token.count { code = 0 }
                    else if code == 0 && before.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) {
                        code = token.count
                    }
                    continue
                }
                guard code == 0, let name = Range(match.range(at: 1), in: line) else { continue }
                if let prior = before.last, prior.isLetter || prior.isNumber || prior == "_" { continue }
                guard before.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) else { continue }
                result.append((String(text[name]), range))
            }
        }
        return result
    }
}
