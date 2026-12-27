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
                let bullet = content.prefixMatch(of: #/([-*+]|[0-9]{1,9}[.)])(?:[ \t]+|$)/#)
                let rest = content[(bullet?.range.upperBound ?? content.startIndex)...]
                if rest.first == "[", let task = rest.prefixMatch(of: #/\[([ xX])\](?:[ \t]+|$)/#) {
                    kind = .task(task.1 != " ")
                    body = String(rest[task.range.upperBound...])
                    if id == taskLine { checkbox = task.1.startIndex }
                } else if let bullet {
                    kind = .bullet(bullet.1.count == 1 ? "•" : String(bullet.1))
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

    private static func openingFence(_ content: Substring) -> Substring? {
        guard let mark = content.first, mark == "`" || mark == "~" else { return nil }
        let run = content.prefix(while: { $0 == mark })
        guard run.count >= 3, mark != "`" || !content[run.endIndex...].contains("`") else { return nil }
        return run
    }

    private static func closes(_ line: Substring, fence: Substring) -> Bool {
        let content = line.drop(while: \.isWhitespace)
        return content.hasPrefix(fence)
            && content.drop(while: { $0 == fence.first }).allSatisfy(\.isWhitespace)
    }
}
