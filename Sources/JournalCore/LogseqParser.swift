import Foundation

enum LogseqParser {
    private static let months = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december"
    ]

    static func date(_ stem: String) -> (day: String, noon: Date)? {
        let year: Substring
        let month: Int?
        let day: Int?
        if let m = stem.wholeMatch(of: #/([0-9]{4})([-_.])([0-9]{1,2})\2([0-9]{1,2})/#) {
            (year, month, day) = (m.1, Int(m.3), Int(m.4))
        } else if let m = stem.wholeMatch(of: #/([0-9]{4})([0-9]{2})([0-9]{2})/#) {
            (year, month, day) = (m.1, Int(m.2), Int(m.3))
        } else if let m = stem.wholeMatch(of: #/([0-9]{4})年([0-9]{1,2})月([0-9]{1,2})日/#) {
            (year, month, day) = (m.1, Int(m.2), Int(m.3))
        } else if let m = stem.lowercased().wholeMatch(of: #/([a-z]+) ([0-9]{1,2})(?:st|nd|rd|th)?,? ([0-9]{4})/#),
                  let index = months.firstIndex(where: { $0 == m.1 || $0.prefix(3) == m.1 }) {
            (year, month, day) = (m.3, index + 1, Int(m.2))
        } else {
            return nil
        }
        guard let month, let day else { return nil }
        let key = String(year) + String(format: "-%02d-%02d", month, day)
        guard let noon = CalendarDay.date(key) else { return nil }
        return (key, noon)
    }

    /// Strip only the outer list marker. Nested bullets, links and property lines stay editable.
    static func blocks(_ text: String, isOrg: Bool) -> [String] {
        let body = text.dropFirst(text.first == "\u{FEFF}" ? 1 : 0)
        let markers = isOrg ? "*" : "-+*"
        var result = [String]()
        var lines = [Substring]()
        var fence: Fence?

        func finish() {
            while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
            if !lines.isEmpty { result.append(lines.joined(separator: "\n")) }
            lines.removeAll(keepingCapacity: true)
        }

        for var line in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if let open = fence {
                if open.ends(on: line) { fence = nil }
            } else {
                if let marker = line.first, markers.contains(marker),
                   line.dropFirst().first?.isWhitespace != false {
                    finish()
                    line = line.dropFirst(2)
                }
                fence = Fence(opening: line, isOrg: isOrg)
            }
            if !lines.isEmpty || !line.allSatisfy(\.isWhitespace) { lines.append(line) }
        }
        finish()
        return result
    }

    /// A block may start with a property instead of a title. Stop looking at
    /// the first child, code example, or line outside the property list.
    static func blockID(_ text: String, isOrg: Bool) -> String? {
        guard text.utf8.contains(UInt8(ascii: ":")) else { return nil }
        let lines = text.split(separator: "\n")
        guard let first = lines.first, Fence(opening: first, isOrg: isOrg) == nil else { return nil }
        for (offset, line) in lines.enumerated() {
            let property = line.trimmingCharacters(in: .whitespaces)
            if property.lowercased().hasPrefix("id::") || property.lowercased().hasPrefix(":id:") {
                return UUID(uuidString: property.dropFirst(4).trimmingCharacters(in: .whitespaces))?.uuidString
            }
            if offset > 0, property.hasPrefix("- ") || property.hasPrefix("+ ") || property.hasPrefix("* ")
                || (!property.contains("::") && !property.hasPrefix(":")) { break }
        }
        return nil
    }

    static func startsWithCode(_ text: String, isOrg: Bool) -> Bool {
        let first = text.prefix { !$0.isNewline }
        return Fence(opening: first, isOrg: isOrg) != nil
    }

    private enum Fence {
        case markdown(Character, Int)
        case org(String)

        init?(opening line: Substring, isOrg: Bool) {
            let content = line.drop(while: \.isWhitespace)
            if isOrg, content.hasPrefix("#+"),
               let token = content.prefix(while: { !$0.isWhitespace }).lowercased().wholeMatch(of: #/#\+begin_([a-z0-9_-]+)/#) {
                self = .org("#+end_" + token.1)
            } else if let mark = content.first, mark == "`" || mark == "~" {
                let count = content.prefix(while: { $0 == mark }).count
                guard count >= 3, mark != "`" || !content.dropFirst(count).contains("`") else { return nil }
                self = .markdown(mark, count)
            } else {
                return nil
            }
        }

        func ends(on line: Substring) -> Bool {
            let content = line.drop(while: \.isWhitespace)
            switch self {
            case .markdown(let mark, let count):
                return content.prefix(while: { $0 == mark }).count >= count
                    && content.drop(while: { $0 == mark }).allSatisfy(\.isWhitespace)
            case .org(let end):
                return content.trimmingCharacters(in: .whitespaces).lowercased() == end
            }
        }
    }
}
