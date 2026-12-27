import XCTest
@testable import JournalCore

final class TopicGraphTests: XCTestCase {
    private func entry(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-12-27", text: text)
    }

    func testTrimAliasDedupeAndEscapes() {
        let note = entry(#"[[ 散步 | Walk ]] [[散步]] [[ ]] [[|空]] \[[示例]] \\[[书籍/日记]] [[🍌]] #散步 ＃天气"#)
        XCTAssertEqual(note.topics, ["散步", "书籍/日记", "🍌"])
        XCTAssertEqual(note.linkedTopics, ["散步", "书籍/日记", "🍌", "天气"])
        XCTAssertTrue(entry("[[坏\n链接]]").topics.isEmpty)
    }

    func testIgnoreExamples() {
        let note = entry("""
        [[写作]] `[[笔记]] #语法` 和 ``[[引用]]``
          ````swift
          [[不应]] #swift
          ```
          [[识别]]
          ````
        [[日常]] #心情
        ~~~text
        [[不会显示]] #讲解
        ~~~
        [[见闻]]
        """)
        XCTAssertEqual(note.linkedTopics, ["写作", "日常", "见闻", "心情"])
    }

    func testCountsPerRecordExcludingTrashAndRelationshipsAmongNeighbors() {
        var deleted = entry("[[A]] #X")
        deleted.deletedAt = Date()
        let graph = TopicGraph(entries: [
            entry("[[A]] #A #B #B"), entry("[[A]] [[B|别名]]"), entry("[[A]] [[C]]"),
            entry("#B #C"), entry("[[单独]]"), deleted
        ])
        XCTAssertEqual(graph.topics.map(\.count), [3, 3, 2, 1])
        XCTAssertEqual(graph.defaultTopic, "A")
        XCTAssertEqual(graph.neighborhood().nodes.map(\.id), ["A", "B", "C"])
        XCTAssertEqual(graph.neighborhood().edges, [.init(from: 0, to: 1, count: 2),
                                                  .init(from: 0, to: 2, count: 1),
                                                  .init(from: 1, to: 2, count: 1)])
        XCTAssertEqual(graph.neighborhood(around: "单独").nodes.count, 1)
        XCTAssertEqual(graph.neighborhood(around: "A", limit: 1).nodes.map(\.id), ["A", "B"])
        XCTAssertTrue(graph.neighborhood(around: "X").nodes.isEmpty)
        XCTAssertNil(TopicGraph(entries: [deleted]).defaultTopic)
    }

    func testHighCardinalityOnlyBuildsVisibleEdges() {
        let many = (0..<500).map { "#t\($0)" }.joined(separator: " ")
        let graph = TopicGraph(entries: [entry(many)])
        XCTAssertEqual(graph.topics.count, 500)
        XCTAssertEqual(graph.neighborhood().nodes.count, 7)
        XCTAssertEqual(graph.neighborhood().edges.count, 21)
    }

    func testOnlyProseAroundMultilineCodeCreatesEdges() {
        let sample = entry("[[真实]] ``示例 ` [[隐藏]]\r\n#隐藏 [[样例]]`` [[关联]]")
        XCTAssertEqual(sample.linkedTopics, ["真实", "关联"])
        XCTAssertEqual(TopicGraph(entries: [sample]).neighborhood().edges.count, 1)
    }

    func testIndentedExamplesAreExcludedFromBulkTopicActions() {
        let sample = entry("    [[代码]] #代码\n\t[[方法]]\n[[正文]]")
        XCTAssertEqual(sample.linkedTopics, ["正文"])
        XCTAssertThrowsError(try TagLibrary(entries: [sample]).applying(.trash, to: "代码", current: [sample]))
    }
}
