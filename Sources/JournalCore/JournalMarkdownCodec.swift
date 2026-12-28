import Foundation

/// One invisible, line-oriented ID per entry. Everything else is ordinary Markdown.
enum JournalMarkdownCodec {
    private static var marker: Regex<(Substring, Substring, Substring, Substring)> {
        #/(?m)^(\\*)<!-- bj:([A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}) -->(\r\n|\n|\r|\z)/#
    }

    private static var mediaHeader: Regex<(Substring, Substring, Substring)> {
        #/(?m)^(\\*)<!-- bj-media -->[ \t]*(\r\n|\n|\r|\z)/#
    }

    /// Only a complete, generated footer denotes attachments. An ordinary
    /// Markdown image in the writer's text remains plain, editable source.
    static func markdown(text: String, media: [JournalMedia], mediaPath: String = "../Media") -> String {
        let body = text.contains("<!-- bj-media -->") ? text.replacing(mediaHeader) { "\\" + $0.0 } : text
        guard !media.isEmpty else { return body }
        let links = media.map { item in
            (item.isVideo ? "[视频]" : "![图片]") + "(\(mediaPath)/\(item.filename))"
        }
        return body + (body.isEmpty ? "" : "\n\n") + "<!-- bj-media -->\n" + links.joined(separator: "\n")
    }

    static func encode(_ records: [JournalEntry], mediaPath: String = "../Media") -> Data {
        var output = Data()
        for record in records {
            if !output.isEmpty { output.append(10) }
            output.append(contentsOf: "<!-- bj:\(record.id.uuidString) -->\n".utf8)
            // Escape user-supplied marker lines, including already escaped examples.
            let text = markdown(text: record.text, media: record.media, mediaPath: mediaPath)
            if text.contains("<!-- bj:") {
                output.append(contentsOf: text.replacing(marker) { "\\" + $0.0 }.utf8)
            } else {
                output.append(contentsOf: text.utf8)
            }
            output.append(10)
        }
        return output
    }

    struct Block {
        let id: UUID?
        let text: String
        let media: [JournalMedia]
        let damagedFooter: Bool
    }

    private static func contents(_ source: String, id: UUID?) -> Block {
        guard source.contains("<!-- bj-media -->") else {
            return Block(id: id, text: source, media: [], damagedFooter: false)
        }
        var text = source
        var media = [JournalMedia]()
        let headers = source.matches(of: mediaHeader).filter { $0.1.isEmpty }
        if id != nil, headers.count == 1, let header = headers.first {
            // Editors may insert trailing blank lines or Markdown hard-break
            // spaces. Normalize only the footer, never the writer's prose.
            let links = source[header.range.upperBound...].split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let files = links.compactMap { line -> JournalMedia? in
                guard let match = line.wholeMatch(of: #/(!\[图片\]|\[视频\])\((?:\.\.\/){1,2}Media\/([^/]+)\)/#),
                      let item = JournalMedia(filename: String(match.2)),
                      item.isVideo == (match.1 == "[视频]") else { return nil }
                return item
            }
            if !files.isEmpty && files.count == links.count && Set(files).count == files.count {
                text = body(source[..<header.range.lowerBound], newline: header.2, last: false)
                media = files
            }
        }
        if id != nil, text.contains("\\<!-- bj-media -->") {
            text = text.replacing(mediaHeader) { $0.1.isEmpty ? $0.0 : $0.0.dropFirst() }
        }
        // An indented marker may be a literal Markdown code sample. Leave
        // that prose intact, but never let indenting an existing footer
        // silently remove the attachments already recorded in the index.
        let damaged = media.isEmpty && (!headers.isEmpty ||
            source.contains(#/(?m)^\h*<!-- bj-media -->\h*(?:\r\n|\n|\r|\z)/#))
        return Block(id: id, text: text, media: media, damagedFooter: damaged)
    }

    static func decode(_ data: Data) throws -> [Block] {
        guard var file = String(data: data, encoding: .utf8) else { throw JournalError.invalid }
        if file.first == "\u{FEFF}" { file.removeFirst() }
        guard !file.isEmpty else { return [] }
        let headers = file.matches(of: marker).filter { $0.1.isEmpty }
        guard let first = headers.first else { return [contents(file, id: nil)] }
        var result = [Block]()
        var seen = Set<UUID>()
        let preamble = body(file[..<first.range.lowerBound], newline: first.3, last: false)
        if !preamble.isEmpty { result.append(contents(preamble, id: nil)) }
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
            result.append(contents(text, id: id))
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
