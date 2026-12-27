import XCTest
@testable import JournalCore

final class MarkdownInlineTests: XCTestCase {
    func testFormattingPreservesNewlinesAndSkipsLinksInsideCode() {
        let value = MarkdownInline.render("**粗体** *斜体* ~~删掉~~\n\n`#代码 [[例子]]`")
        XCTAssertEqual(String(value.characters), "粗体 斜体 删掉\n\n#代码 [[例子]]")
        let styles = value.runs.compactMap(\.inlinePresentationIntent)
        XCTAssertTrue(styles.contains(.stronglyEmphasized))
        XCTAssertTrue(styles.contains(.emphasized))
        XCTAssertTrue(styles.contains(.strikethrough))
        XCTAssertTrue(styles.contains(.code))
        XCTAssertTrue(value.runs.allSatisfy { $0.link == nil })
    }

    func testInternalTopicsAndAliasesRoundTripWithoutOpeningAScheme() {
        let source = "🍌 [[读书|今天读了]] 和 [[A & B? 50%]] #日常/散步 ＃记录 ab#忽略"
        let value = MarkdownInline.render(source)
        let topics = value.runs.compactMap(\.link).compactMap(MarkdownInline.topic(for:))
        XCTAssertEqual(topics, ["读书", "A & B? 50%", "日常/散步", "记录"])
        XCTAssertEqual(String(value.characters), source)
    }

    func testOnlyRealWebLinksSurviveAndImagesStayLiteral() {
        let source = "[文件](file:///tmp/secret) [脚本](javascript:void) [应用](journal-topic://open?name=test) [网页](https://example.org)"
        let value = MarkdownInline.render(source)
        XCTAssertEqual(value.runs.compactMap(\.link).map(\.absoluteString), ["https://example.org"])
        let image = "![远程](https://example.org/image.png) ![](file:///tmp/file)"
        let literal = MarkdownInline.render(image)
        XCTAssertEqual(String(literal.characters), image)
        XCTAssertTrue(literal.runs.allSatisfy { $0.imageURL == nil && $0.link == nil })
    }

    func testLargeInputFallsBackToLiteralSource() {
        for source in [String(repeating: "**test** #tag ", count: 3_000),
                       String(repeating: "**test**\n", count: 400)] {
            XCTAssertEqual(MarkdownInline.render(source), AttributedString(source))
        }
    }
}
