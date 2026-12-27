import Foundation

/// Only presentation attributes are derived from Markdown. The editor always gets the source.
public enum MarkdownInline {
    private static let topics = try? NSRegularExpression(
        pattern: #"(?<!\\)\[\[([^\[\]|\r\n]+)(?:\|[^\[\]\r\n]*)?\]\]|(?<![\p{L}\p{N}_\\])[#＃]([\p{L}\p{N}_][\p{L}\p{N}\p{M}_\-/]*)"#
    )
    private static let markers = CharacterSet(charactersIn: "*_~`[<:\\")

    public static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false
    }

    public static func topic(for url: URL) -> String? {
        guard url.scheme == "journal-topic", url.host == "open" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
    }

    public static func render(_ source: String) -> AttributedString {
        guard source.utf8.count <= 32_768,
              source.utf8.count < 400 || source.lazy.filter(\.isNewline).prefix(400).count < 400 else {
            return AttributedString(source)
        }
        var text = AttributedString(source)
        // Images (including an empty alt) stay literal. Never expose an attachment to the renderer.
        if source.rangeOfCharacter(from: markers) != nil,
           !source.contains("!["), !source.contains("\\[["), !source.contains("\\#"),
           let parsed = try? AttributedString(markdown: source, options: .init(
               interpretedSyntax: .inlineOnlyPreservingWhitespace
           )), !parsed.characters.isEmpty, !parsed.runs.contains(where: { $0.imageURL != nil }) {
            text = parsed
            // Only exact, app-local journal references and web links are interactive.
            for run in parsed.runs {
                if let link = run.link, !isWebLink(link), JournalReference.target(for: link) == nil {
                    text[run.range].link = nil
                }
            }
        }
        guard let topics, source.contains("[[") || source.contains("#") || source.contains("＃") else {
            return text
        }
        let visible = String(text.characters)
        let matches = topics.matches(in: visible, range: NSRange(visible.startIndex..., in: visible))
        for match in matches {
            let capture = match.range(at: 1).location == NSNotFound ? 2 : 1
            guard let title = Range(match.range(at: capture), in: visible),
                  let range = Range(match.range, in: text),
                  text[range].runs.allSatisfy({
                      $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true
                  }) else { continue }
            let target = visible[title].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else { continue }
            var url = URLComponents()
            url.scheme = "journal-topic"
            url.host = "open"
            url.queryItems = [URLQueryItem(name: "name", value: target)]
            text[range].link = url.url
        }
        return text
    }
}
