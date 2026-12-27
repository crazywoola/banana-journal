import Foundation

/// One invisible, line-oriented ID per entry. Everything else is ordinary Markdown.
enum JournalMarkdownCodec {
    private static var marker: Regex<(Substring, Substring, Substring, Substring)> {
        #/(?m)^(\\*)<!-- bj:([A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}) -->(\r\n|\n|\r|\z)/#
    }

    static func encode(_ records: [JournalEntry]) -> Data {
        var output = Data()
        for record in records {
            if !output.isEmpty { output.append(10) }
            output.append(contentsOf: "<!-- bj:\(record.id.uuidString) -->\n".utf8)
            // Escape user-supplied marker lines, including already escaped examples.
            let text = record.text
            if text.contains("<!-- bj:") {
                output.append(contentsOf: text.replacing(marker) { "\\" + $0.0 }.utf8)
            } else {
                output.append(contentsOf: text.utf8)
            }
            output.append(10)
        }
        return output
    }

    static func decode(_ data: Data) throws -> [(id: UUID?, text: String)] {
        guard var file = String(data: data, encoding: .utf8) else { throw JournalError.invalid }
        if file.first == "\u{FEFF}" { file.removeFirst() }
        guard !file.isEmpty else { return [] }
        let headers = file.matches(of: marker).filter { $0.1.isEmpty }
        guard let first = headers.first else { return [(nil, file)] }
        var result = [(UUID?, String)]()
        var seen = Set<UUID>()
        let preamble = body(file[..<first.range.lowerBound], newline: first.3, last: false)
        if !preamble.isEmpty { result.append((nil, preamble)) }
        for (index, header) in headers.enumerated() {
            guard let id = UUID(uuidString: String(header.2)), seen.insert(id).inserted else {
                throw JournalError.invalid
            }
            let last = index == headers.count - 1
            let end = last ? file.endIndex : headers[index + 1].range.lowerBound
            var text = body(file[header.range.upperBound..<end], newline: header.3, last: last)
            if text.contains("\\<!-- bj:") {
                text = text.replacing(marker) { $0.0.dropFirst() }
            }
            result.append((id, text))
        }
        return result
    }

    // Remove only the separator written by this codec, preserving the author's
    // trailing blank lines and even a literal CR immediately before our LF.
    private static func body(_ text: Substring, newline: Substring, last: Bool) -> String {
        var bytes = text.utf8
        let eol = newline.utf8
        for _ in 0..<(last ? 1 : 2) {
            guard !eol.isEmpty, bytes.suffix(eol.count).elementsEqual(eol) else { break }
            bytes = bytes.dropLast(eol.count)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
