import XCTest
@testable import JournalCore

final class MarkdownPreviewTests: XCTestCase {
    func testBlocksKeepOriginalLineNumbersAndInlineSource() {
        let text = "## 标题\n第一行\n\n#标签 [[链接]] **粗体**\n> 引文\n  - 一\n\t  12. 二\n+ 三\n"
        let blocks = MarkdownPreview.blocks(text)
        XCTAssertEqual(blocks.map(\.id), [0, 1, 4, 5, 6, 7, 8])
        XCTAssertEqual(blocks.map(\.kind), [
            .heading(2), .prose, .quote, .bullet("•"), .bullet("12."), .bullet("•"), .prose
        ])
        XCTAssertEqual(blocks.map(\.text), ["标题", "第一行\n\n#标签 [[链接]] **粗体**", "引文", "一", "二", "三", ""])
        XCTAssertEqual(blocks.map(\.indent), [0, 0, 0, 1, 2, 0, 0])
    }

    func testTasksOnlyChangeOneCheckboxAndKeepOriginalWhitespace() {
        let text = "🍌\r\n- [ ] 一\r\n\t* [x] 二\r\n  1.  [X]\t三  \r\n[ ] 四"
        let blocks = MarkdownPreview.blocks(text)
        XCTAssertEqual(blocks.map(\.kind), [.prose, .task(false), .task(true), .task(true), .task(false)])
        XCTAssertEqual(blocks.map(\.text), ["🍌", "一", "二", "三  ", "四"])
        XCTAssertEqual(MarkdownPreview.togglingTask(in: text, line: 3),
                       "🍌\r\n- [ ] 一\r\n\t* [x] 二\r\n  1.  [ ]\t三  \r\n[ ] 四")
        let done = MarkdownPreview.togglingTask(in: text, line: 4)
        XCTAssertTrue(done.hasSuffix("[x] 四"))
        XCTAssertEqual(MarkdownPreview.togglingTask(in: done, line: 4), text)
    }

    func testCodeFencesProtectLiteralCheckboxesEvenWhenUnclosed() {
        let text = "````swift\n  # code\n```\n- [ ] example\n````\n- [ ] real\n~~~\n[x] done"
        let blocks = MarkdownPreview.blocks(text)
        XCTAssertEqual(blocks.map(\.id), [0, 5, 6])
        XCTAssertEqual(blocks.map(\.kind), [.code, .task(false), .code])
        XCTAssertEqual(blocks.map(\.text), ["  # code\n```\n- [ ] example", "real", "[x] done"])
        for line in [3, 7] {
            XCTAssertEqual(MarkdownPreview.togglingTask(in: text, line: line), text)
        }
        XCTAssertTrue(MarkdownPreview.togglingTask(in: text, line: 5).contains("- [x] real"))
    }

    func testOrdinaryTextAndInvalidTogglesStayLiteral() {
        let text = "\n#tag\n-3\n  **bold**\n[x](https://example.org)\ntext [ ]\n```literal```"
        let blocks = MarkdownPreview.blocks(text)
        XCTAssertEqual(blocks.map(\.kind), [.prose])
        XCTAssertEqual(blocks.first?.text, text)
        for line in -1...8 {
            XCTAssertEqual(MarkdownPreview.togglingTask(in: text, line: line), text)
        }
    }

    func testOversizedNotesStayLiteralByLinesOrUTF8Bytes() {
        let task = "- [ ] "
        for text in [task + String(repeating: "中", count: 11_000),
                     task + String(repeating: "\n", count: 400)] {
            let blocks = MarkdownPreview.blocks(text)
            XCTAssertEqual(blocks.map(\.kind), [.prose])
            XCTAssertEqual(blocks.first?.text, text)
            XCTAssertEqual(MarkdownPreview.togglingTask(in: text, line: 0), text)
        }
        XCTAssertEqual(MarkdownPreview.blocks(task + String(repeating: "\n", count: 399)).first?.kind, .task(false))
    }
}
