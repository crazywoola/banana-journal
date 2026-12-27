import XCTest
@testable import JournalCore

final class LogseqParserTests: XCTestCase {
    func testSupportedNamesUseLocalNoon() throws {
        for name in ["2025_12_03", "2025-12-03", "2025.12.3", "20251203", "2025年12月3日",
                     "Dec 3rd, 2025", "December 3, 2025", "DEC 03 2025"] {
            let (key, noon) = try XCTUnwrap(LogseqParser.date(name), name)
            XCTAssertEqual(key, "2025-12-03", name)
            XCTAssertEqual(CalendarDay.key(noon), key)
            XCTAssertEqual(CalendarDay.calendar.component(.hour, from: noon), 12)
        }
        XCTAssertEqual(LogseqParser.date("2024年2月29日")?.day, "2024-02-29")
    }

    func testRejectsInvalidAndAmbiguousNames() {
        for name in ["", "0000-02-20", "2025_02_29", "2025_04_31", "2025_13_01", "20250001",
                     "2025-12_03", "03-12-2025", "2025-12-03 copy", "Decemberx 3, 2025", "notes"] {
            XCTAssertNil(LogseqParser.date(name), name)
        }
    }

    func testMarkdownPreservesOutlineAndProperties() {
        let input = "\u{FEFF}\r\n- TODO 看 [[书]] #阅读\r\n  id:: abc\r\n\t- 子项\r\n    续行\r\n\r\n+ 想法\r* 休息\n- "
        XCTAssertEqual(LogseqParser.blocks(input, isOrg: false), [
            "TODO 看 [[书]] #阅读\n  id:: abc\n\t- 子项\n    续行", "想法", "休息"
        ])
    }

    func testFencesAllowMarkerLinesAndShorterRuns() {
        let code = "````markdown\n- literal\n```\n+ literal\n````"
        let another = "~~~\n* literal\n~~~"
        let input = "- \(code)\n- \(another)\n- done"
        XCTAssertEqual(LogseqParser.blocks(input, isOrg: false), [code, another, "done"])
    }

    func testOrgPreservesChildHeadingsAndSourceBlocks() {
        let first = "记录\n:PROPERTIES:\n:ID: abc\n:END:\n** 子标题\n- 内容"
        let code = "#+BEGIN_SRC text\n* literal\n#+end_src"
        let input = "* \(first)\n* \(code)\n* 结尾"
        XCTAssertEqual(LogseqParser.blocks(input, isOrg: true), [first, code, "结尾"])
    }

    func testEmptyBlocksAndOrdinaryText() {
        XCTAssertEqual(LogseqParser.blocks("\n-\n-   \n\t\n", isOrg: false), [])
        XCTAssertEqual(LogseqParser.blocks("日记\n\n**重点**\n-1 度\n- 新内容", isOrg: false),
                       ["日记\n\n**重点**\n-1 度", "新内容"])
    }

    func testInlineTripleBackticksDoNotSwallowFollowingBlocks() {
        XCTAssertEqual(LogseqParser.blocks("- ```code```\n- 继续\n- 结束", isOrg: false),
                       ["```code```", "继续", "结束"])
    }
}
