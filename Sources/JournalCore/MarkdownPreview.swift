import Foundation

/// A lightweight preview. Source line numbers stay stable even when several lines share a view.
public enum MarkdownPreview {
    public struct Block: Identifiable, Equatable, Sendable {
        public let id: Int
        public let text: String
        public let kind: Kind
        public let indent: Int
    }

    public enum Kind: Equatable, Sendable {
        case prose, heading(Int), quote, bullet(String), task(Bool), code
    }

    public static func blocks(_ text: String) -> [Block] {
        parse(text, taskLine: nil).blocks
    }

    public static func togglingTask(in text: String, line: Int) -> String {
        guard let index = parse(text, taskLine: line).checkbox else { return text }
        var copy = text
        copy.replaceSubrange(index...index, with: text[index] == " " ? "x" : " ")
        return copy
    }

    /// The preview's rendering budget must not hide a task from the sidebar
    /// or weekly review. Scan one line at a time and stop at the first hit.
    static func hasOpenTask(in text: String) -> Bool {
        guard text.contains("[ ]") else { return false }
        var remaining = text[...]
        var fence: Substring?
        while !remaining.isEmpty {
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let line = remaining[..<end]
            remaining = end == remaining.endIndex ? remaining[end...] : remaining[remaining.index(after: end)...]
            if let open = fence {
                if closes(line, fence: open) { fence = nil }
                continue
            }
            let content = line.drop { $0 == " " || $0 == "\t" }
            if let open = openingFence(content) { fence = open; continue }
            if content.contains("[ ]"), taskMarker(listItem(content).rest)?.value == " " { return true }
        }
        return false
    }

    private static func listItem(_ content: Substring) -> (bullet: Substring?, rest: Substring) {
        let bullet = content.prefixMatch(of: #/([-*+]|[0-9]{1,9}[.)])(?:[ \t]+|$)/#)
        return (bullet?.1, content[(bullet?.range.upperBound ?? content.startIndex)...])
    }

    private static func taskMarker(_ rest: Substring) -> (value: Substring, end: String.Index)? {
        guard rest.first == "[", let task = rest.prefixMatch(of: #/\[([ xX])\](?:[ \t]+|$)/#) else { return nil }
        return (task.1, task.range.upperBound)
    }

    /// Use the preview's own scanner for toggles so a literal checkbox in code is never edited.
    private static func parse(_ text: String, taskLine: Int?) -> (blocks: [Block], checkbox: String.Index?) {
        let fallback = Block(id: 0, text: text, kind: .prose, indent: 0)
        guard text.utf8.count <= 32_768 else { return ([fallback], nil) }
        let lines = text.split(maxSplits: 400, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= 400 else { return ([fallback], nil) }
        var result = [Block]()
        var checkbox: String.Index?
        var proseStart = 0
        var i = 0

        func source(_ range: Range<Int>) -> String {
            guard !range.isEmpty else { return "" }
            return String(text[lines[range.lowerBound].startIndex..<lines[range.upperBound - 1].endIndex])
        }

        func emitProse(until end: Int) {
            guard proseStart < end else { return }
            result.append(Block(id: proseStart, text: source(proseStart..<end), kind: .prose, indent: 0))
        }

        while i < lines.count {
            let id = i
            let line = lines[i]
            i += 1
            let spaces = line.prefix { $0 == " " || $0 == "\t" }
            let content = line[spaces.endIndex...]
            // Most lines are plain journal text. Avoid running Markdown regexes on them.
            guard let first = content.first, first.isNumber || "`~#>-*+[".contains(first) else { continue }
            let indent = spaces.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
            let kind: Kind
            let body: String
            if let fence = openingFence(content), i < lines.count {
                let start = i
                while i < lines.count && !closes(lines[i], fence: fence) { i += 1 }
                kind = .code
                body = source(start..<i)
                if i < lines.count { i += 1 }
            } else if first == "#", let heading = content.prefixMatch(of: #/(#{1,6})[ \t]+/#),
                      heading.range.upperBound < content.endIndex {
                kind = .heading(heading.1.count)
                body = String(content[heading.range.upperBound...])
            } else if first == ">", content.count > 1 {
                kind = .quote
                body = String(content.dropFirst().drop(while: \.isWhitespace))
            } else {
                let (bullet, rest) = listItem(content)
                if let task = taskMarker(rest) {
                    kind = .task(task.value != " ")
                    body = String(rest[task.end...])
                    if id == taskLine { checkbox = task.value.startIndex }
                } else if let bullet {
                    kind = .bullet(bullet.count == 1 ? "•" : String(bullet))
                    body = String(rest)
                } else {
                    continue
                }
            }
            emitProse(until: id)
            result.append(Block(id: id, text: body, kind: kind, indent: indent))
            proseStart = i
        }
        emitProse(until: i)
        return (result, checkbox)
    }

    static func openingFence(_ content: Substring) -> Substring? {
        guard let mark = content.first, mark == "`" || mark == "~" else { return nil }
        let run = content.prefix(while: { $0 == mark })
        guard run.count >= 3, mark != "`" || !content[run.endIndex...].contains("`") else { return nil }
        return run
    }

    static func closes(_ line: Substring, fence: Substring) -> Bool {
        let content = line.drop(while: \.isWhitespace)
        return content.hasPrefix(fence)
            && content.drop(while: { $0 == fence.first }).allSatisfy(\.isWhitespace)
    }
}
