import XCTest
@testable import JournalCore

final class TopicGraphTests: XCTestCase {
    private func entry(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-12-27", text: text)
    }

    func testGraphExcerptKeepsInlineMeaningAndNeverChangesTheRequest() throws {
        let source = "在 [[公园|湿地]] 看见 [[白鹭]]。 [[观察]] #周末"
        XCTAssertEqual(TopicGraph.excerpt(source), "在 湿地 看见 白鹭。")
        XCTAssertEqual(TopicGraph.excerpt("正在读 [[书籍/写作|写作]]"), "正在读 写作")
        XCTAssertEqual(TopicGraph.excerpt("C# 学习笔记\n#学习 [[开发]]"), "C# 学习笔记")
        XCTAssertEqual(TopicGraph.excerpt("今天读到 #哲学"), "今天读到 #哲学")
        let graph = TopicGraph(entries: [entry(source)])
        let selected = try graph.focus(around: "观察").entries
        XCTAssertEqual(selected.map(\.text), [source])
        XCTAssertTrue(try JournalInsights.preview(selected).contains(source))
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

    func testFocusPrefersSpecificRepeatedConnectionsOverPopularAndIncidentalLabels() throws {
        let specific = (1...3).map { entry("第\($0)次看到白鹭 [[河畔|河边]] ＃观鸟") }
        let generic = (1...100).map { entry("随手记\($0) #日常" + ($0 <= 4 ? " #河畔" : "")) }
        let other = [entry("#河畔 #路过 偶遇"), entry("#观鸟 在别处"), entry("#河畔 随笔")]
        let notes = specific + generic + other
        let graph = TopicGraph(entries: notes)
        XCTAssertEqual(graph.defaultTopic, "日常")
        let focus = try graph.focus()
        XCTAssertEqual(focus.neighborhood.nodes.map(\.id), ["河畔", "观鸟"])
        XCTAssertEqual(focus.neighborhood.nodes.map(\.count), [9, 4])
        XCTAssertEqual(focus.neighborhood.edges, [.init(from: 0, to: 1, count: 3)])
        XCTAssertEqual(focus.matches, ["观鸟": 3])
        XCTAssertEqual(Set(focus.entries.map(\.id)), Set(specific.map(\.id)))
        for note in specific { XCTAssertEqual(focus.reasons[note.id], ["观鸟"]) }
        let shuffled = try TopicGraph(entries: notes.reversed()).focus(around: "河畔")
        XCTAssertEqual(shuffled.neighborhood, focus.neighborhood)
        XCTAssertEqual(shuffled.entries, focus.entries)
    }

    func testFocusPenalizesCrowdedRowsAndDoesNotPadWithWeakEvidence() throws {
        let real = entry("[[写作]] #读书 把阅读札记扩写成随笔。")
        let crowded = entry("#写作 #读书 #运动 #会议 #日常 #旅行 无关合集")
        let notes = [real, crowded, entry("#写作 只提到中心"), entry("#读书 只提到邻居")]
        let focus = try TopicGraph(entries: notes).focus(around: "写作")
        XCTAssertEqual(focus.entries, [real])
        XCTAssertEqual(focus.matches, ["读书": 2], "Counts report real co-occurrences, not scores")
        XCTAssertEqual(focus.neighborhood.nodes.map(\.id), ["写作", "读书"])
    }

    func testImportedIndexIsSearchableButDoesNotCrowdOutADirectLink() throws {
        let many = (0..<500).map { "#t\($0)" }.joined(separator: " ")
        let direct = entry("观察 [[清晨|早晨]] 的 #光影")
        let graph = TopicGraph(entries: [entry("索引 " + many), direct])
        XCTAssertEqual(graph.topics.count, 502)
        let focus = try graph.focus()
        XCTAssertEqual(focus.entries, [direct])
        XCTAssertEqual(focus.neighborhood.nodes.count, 2)
        XCTAssertEqual(focus.neighborhood.edges, [.init(from: 0, to: 1, count: 1)])
        let index = try graph.focus(around: "t1")
        XCTAssertEqual(index.neighborhood.nodes.map(\.id), ["t1"])
        XCTAssertTrue(index.entries.isEmpty)
    }

    func testFocusLimitsAndTieBreakersKeepEvidenceOnDisplayedTopics() throws {
        let notes = (0..<10).map { entry("观察\($0) #center #t\($0)") }
        let graph = TopicGraph(entries: notes.reversed())
        let focus = try graph.focus(around: "center", neighborLimit: .max, entryLimit: .max)
        XCTAssertEqual(focus.neighborhood.nodes.map(\.id), ["center", "t0", "t1", "t2", "t3"])
        XCTAssertEqual(focus.neighborhood.edges.count, 4)
        XCTAssertEqual(focus.entries.count, 3)
        for note in focus.entries {
            let reasons = try XCTUnwrap(focus.reasons[note.id])
            XCTAssertEqual(reasons, note.tags.filter { $0 != "center" })
            XCTAssertTrue(Set(reasons).isSubset(of: focus.matches.keys))
        }
        let narrow = try graph.focus(around: "center", neighborLimit: 1)
        XCTAssertEqual(narrow.entries, [notes[0]])
        XCTAssertTrue(try graph.focus(around: "missing").neighborhood.nodes.isEmpty)
        let empty = try graph.focus(around: "center", neighborLimit: -1, entryLimit: -1)
        XCTAssertEqual(empty.neighborhood.nodes.count, 1)
        XCTAssertTrue(empty.entries.isEmpty)
    }

    func testSingleTopicSkipsCodeAndMetadataOnlyRowsAndDeduplicatesProse() throws {
        let original = entry("#A 第一次   散步")
        var newer = entry("第一次 散步 [[A|别名]]")
        newer.day = "2026-12-28"
        let notes = [original, newer, entry("#A"), entry("#A \u{60}工作\u{60}"), entry("[[A|散步]] #A"),
                     JournalEntry(day: "2026-02-31", text: "日期错误 #A"),
                     JournalEntry(day: "2026-12-27", text: "已删 #A #Z", deletedAt: Date())]
        let focus = try TopicGraph(entries: notes).focus(around: "A")
        XCTAssertEqual(focus.neighborhood.nodes.map(\.id), ["A"])
        XCTAssertEqual(focus.entries, [newer])
        XCTAssertEqual(focus.reasons[newer.id], [])
        XCTAssertTrue(focus.matches.isEmpty)
    }

    func testDifferentStrongConnectionsAndDaysHavePriorityOverRecency() throws {
        let older = JournalEntry(day: "2026-12-22", text: "阅读 #A #C")
        let otherDay = JournalEntry(day: "2026-12-20", text: "公园 #A #B")
        let recent = [entry("看展 #A #B"), entry("出门 #A #B"), entry("坐车 #A #C"), entry("散步 #A #C")]
        let focus = try TopicGraph(entries: recent + [older, otherDay]).focus(around: "A", entryLimit: 2)
        XCTAssertEqual(Set(focus.entries.map(\.day)).count, 2)
        XCTAssertEqual(Set(focus.reasons.values.flatMap { $0 }), ["B", "C"])
    }

    func testOversizedRecordsAreOfferedSeparatelyAndNeverClippedOrSent() throws {
        let long = entry(String(repeating: "字", count: JournalInsights.maxEntryCharacters) + " [[书]] #摘录")
        let short = entry("读书时留意到一个细节 [[书]] #摘录")
        let combined = try TopicGraph(entries: [long, short]).focus(around: "书")
        XCTAssertEqual(combined.entries, [short])
        XCTAssertEqual(combined.longEntry, long)
        XCTAssertEqual(combined.reasons[long.id], ["摘录"])
        XCTAssertNoThrow(try JournalInsights.preview(combined.entries))
        let bytes = entry("#书 a" + String(repeating: "\u{0301}", count: 17_000))
        let alone = try TopicGraph(entries: [bytes]).focus()
        XCTAssertEqual(alone.longEntry, bytes)
        XCTAssertTrue(alone.entries.isEmpty)
    }

    func testCancelledFocusNeverReturnsAStaleSelection() async throws {
        let graph = TopicGraph(entries: [entry("一起 #A #B")])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try graph.focus()
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled request cannot replace the current topic")
        } catch is CancellationError {}
    }
}
