import Foundation
import XCTest
@testable import JournalCore

final class JournalMarkdownCodecTests: XCTestCase {
    private typealias Codec = JournalMarkdownCodec

    private func note(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-06-03", text: text)
    }

    func testOrderedReadableMarkdownAndExternalEdits() throws {
        let a = note("# 标题\n\n- [ ] 散步")
        let b = note("**第二条**")
        let encoded = Codec.encode([a, b])
        let markdown = String(decoding: encoded, as: UTF8.self)
        XCTAssertEqual(markdown, "<!-- bj:\(a.id) -->\n\(a.text)\n\n<!-- bj:\(b.id) -->\n\(b.text)\n")
        let edited = markdown.replacingOccurrences(of: "[ ]", with: "[x]")
        let decoded = try Codec.decode(Data(edited.utf8))
        XCTAssertEqual(decoded.map(\.id), [a.id, b.id])
        XCTAssertEqual(decoded.map(\.text), ["# 标题\n\n- [x] 散步", b.text])
    }

    func testRoundTripExactBytesIncludingReservedLines() throws {
        let marker = "<!-- bj:\(UUID()) -->"
        let texts = [
            "", "👨‍👩‍👦 e\u{301}\n   ", "\n\n", "\r", "正文\r\n\r\n", "\u{FEFF}原文",
            marker, "前文\n\(marker)\n\\\(marker)\n\\\\\(marker)",
            "段落中 \(marker) 不转义", marker + "\r", "末行\r"
        ]
        let entries = texts.map(note)
        let decoded = try Codec.decode(Codec.encode(entries))
        XCTAssertEqual(decoded.map(\.id), entries.map(\.id))
        XCTAssertEqual(decoded.map { Data($0.text.utf8) }, texts.map { Data($0.utf8) })
    }

    func testUnmarkedTextAndPrefaceRemainReadable() throws {
        let plain = "## 外部日记\n\n想法\n"
        let unmarked = try Codec.decode(Data(plain.utf8))
        XCTAssertEqual(unmarked.count, 1)
        XCTAssertNil(unmarked[0].id)
        XCTAssertEqual(unmarked[0].text, plain)
        let entry = note("内容")
        let prefaced = try Codec.decode(Data("新增想法\n\n".utf8) + Codec.encode([entry]))
        XCTAssertEqual(prefaced.map(\.id), [nil, entry.id])
        XCTAssertEqual(prefaced.map(\.text), ["新增想法", "内容"])
        XCTAssertTrue(try Codec.decode(Codec.encode([])).isEmpty)
    }

    func testCRLFBOMAndMissingFinalNewline() throws {
        let first = UUID(), second = UUID()
        let file = "\u{FEFF}<!-- bj:\(first) -->\r\n甲\r\n乙\r\n\r\n<!-- bj:\(second) -->\r\n丙"
        let records = try Codec.decode(Data(file.utf8))
        XCTAssertEqual(records.map(\.id), [first, second])
        XCTAssertEqual(records.map(\.text), ["甲\r\n乙", "丙"])
    }

    func testInvalidBytesAndDuplicateIDsFailClosed() {
        let value = note("不能自动丢弃")
        XCTAssertThrowsError(try Codec.decode(Codec.encode([value, value])))
        XCTAssertThrowsError(try Codec.decode(Data([0xC3, 0x28])))
    }
}
