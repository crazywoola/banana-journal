import XCTest
@testable import JournalCore

final class JournalSuggestionsTests: XCTestCase {
    private func note(_ text: String, day: String = "2026-12-27") -> JournalEntry {
        JournalEntry(day: day, text: text)
    }

    func testGraphVotesAcrossHashtagsAndAliasedLinks() {
        let strong = note("#SwiftUI [[表单|输入控件]] #iOS [[Apple Watch]]")
        let weak = note("#表单 #iOS 音频管理")
        let result = JournalSuggestions(text: "完善 [[SwiftUI]] #表单", entries: [weak, strong])
        XCTAssertEqual(result.related.map(\.id), [strong.id, weak.id])
        XCTAssertEqual(result.tags, ["iOS"])
    }

    func testExcludesTrashCurrentDuplicatesAndExistingTopics() {
        let current = note("#iOS [[阅读]] #旧版本")
        var deleted = note("#iOS #不再需要")
        deleted.deletedAt = Date()
        let original = note("#iOS 用上了 #SwiftUI")
        let duplicate = note("   #ios 用上了 #swiftui   ")
        let query = "测试 [[iOS]]"
        let result = JournalSuggestions(text: query, entries: [
            current, deleted, original, duplicate, note(query)
        ], excluding: current.id)
        XCTAssertEqual(result.tags, ["SwiftUI"])
        XCTAssertEqual(result.related.map(\.id), [original.id])
    }

    func testNoSuggestionsForNoiseOrCode() {
        let notes = [note("今天散步 #开心"), note("昨天 #写作"), note("`#iOS`")]
        for query in [" ", "今天的事情", "planet", "`#iOS`", "```swift\n#iOS 会议\n```"] {
            let result = JournalSuggestions(text: query, entries: notes)
            XCTAssertTrue(result.related.isEmpty)
            XCTAssertTrue(result.tags.isEmpty)
            XCTAssertFalse(result.tip.isEmpty)
        }
    }

    func testTermSimilarityAndStrongTopicMentions() {
        let expected = note("咖啡馆读书和练习 #速写")
        let result = JournalSuggestions(text: "咖啡馆练习线条", entries: [
            expected, note("雨天在家看电视 #休息")
        ])
        XCTAssertEqual(result.related.map(\.id), [expected.id])
        XCTAssertTrue(result.tags.contains("速写"))

        let english = JournalSuggestions(text: "Trying SwiftUI today", entries: [note("#SwiftUI #macOS")])
        XCTAssertEqual(english.tags.first, "SwiftUI")
        XCTAssertTrue(english.tags.contains("macOS"))

        let detailed = note("用 SwiftUI 实现一个联想搜索，之后考虑适配 #iOS #开发")
        let named = JournalSuggestions(text: "打算用 SwiftUI 智能管理日记", entries: [detailed])
        XCTAssertEqual(named.related.map(\.id), [detailed.id])
        XCTAssertTrue(named.tags.contains("iOS"))
    }

    func testActionableChineseAndEnglishTipsWithoutHistory() {
        let cases = [
            ("- [ ] 周末买菜", "待办", "动作"),
            ("今天读完了一本书", "阅读", "观点"),
            ("今天有点难过", "心情", "感受"),
            ("学习新知识", "学习", "例子"),
            ("Meeting with the team", "会议", "负责"),
            ("Sprint retrospective", "复盘", "预期"),
            ("Plan next week", "待办", "下一步")
        ]
        for (text, tag, fragment) in cases {
            let result = JournalSuggestions(text: text, entries: [])
            XCTAssertTrue(result.tags.contains(tag), text)
            XCTAssertTrue(result.tip.contains(fragment), text)
            XCTAssertTrue(result.related.isEmpty)
        }
    }

    func testResultsAreCappedAndStable() {
        let entries = (1...7).map { note("[[路线]] #主题\($0)", day: "2026-11-0\($0)") }
        let result = JournalSuggestions(text: "计划新的 #路线", entries: entries)
        XCTAssertEqual(result.tags.count, 3)
        XCTAssertEqual(result.related.count, 3)
        XCTAssertEqual(result.related.first?.id, entries.last?.id)
        XCTAssertEqual(result.tags, JournalSuggestions(text: "计划新的 #路线", entries: entries.reversed()).tags)
    }
}
