import XCTest
@testable import JournalCore

final class TagLibraryTests: XCTestCase {
    private let time = Date(timeIntervalSinceReferenceDate: 100)

    private func note(_ text: String, day: String = "2026-12-27", deleted: Bool = false) -> JournalEntry {
        JournalEntry(day: day, createdAt: time, modifiedAt: time, text: text, deletedAt: deleted ? time : nil)
    }

    func testCountsDistinctRecordsAndUsesLatestPreview() throws {
        let old = note("昨天 #旅行 #旅行 [[旅行|别名]]", day: "2026-12-26")
        let latest = note("今天\n[[旅行]]")
        let index = TagLibrary(entries: [old, note("#旅行 [[旧主题]]", deleted: true), latest])
        let topic = try XCTUnwrap(index.topics.first)
        XCTAssertEqual(index.topics.map(\.id), ["旅行"])
        XCTAssertEqual(topic.count, 2)
        XCTAssertEqual(topic.tagged, 1)
        XCTAssertEqual(topic.linked, 2)
        XCTAssertEqual(topic.preview, "今天 [[旅行]]")
        XCTAssertEqual(index.recent("旅行"), [latest, old])
        XCTAssertEqual(index.recent("旅行", limit: 1), [latest])
        XCTAssertTrue(index.recent("旅行", limit: -1).isEmpty)
    }

    func testAllRelatedRecordsKeepFullTextAndOrder() {
        let body = String(repeating: "多行内容\n", count: 80)
        let records = (1...9).map { note(body + "#主题 [[主题]]", day: "2026-12-0\($0)") }
        let index = TagLibrary(entries: records + [note("#主题", deleted: true), note("#主题/子分类")])
        XCTAssertEqual(Array(index.records(for: "主题")), Array(records.reversed()))
        XCTAssertEqual(index.records(for: "主题").count, index.topics.first?.count)
        XCTAssertTrue(index.records(for: "无匹配项").isEmpty)
    }

    func testSearchOrderAndHierarchy() {
        let lib = TagLibrary(entries: [
            note("#项目 #项目/旅行 #项目/旅行/住宿 #日常 [[SwiftUI|视图]]"),
            note("＃项目/旅行 [[项目/会议]] #Swift")
        ])
        XCTAssertEqual(lib.groups().first?.topics.first?.id, "项目/旅行")
        XCTAssertEqual(lib.groups(search: "swift", order: .name).first?.topics.map(\.id), ["Swift", "SwiftUI"])
        XCTAssertEqual(lib.groups(search: "[[Swift]]").first?.topics.map(\.id), ["SwiftUI"])
        XCTAssertEqual(lib.groups(search: "＃swift").first?.topics.map(\.id), ["Swift"])
        XCTAssertEqual(lib.groups(scope: .links).first?.topics.count, 2)
        XCTAssertEqual(lib.groups(scope: .tags).first?.topics.count, 5)
        let branch = lib.groups(order: .hierarchy).first { $0.id == "项目" }
        XCTAssertEqual(Set(branch?.topics.map(\.id) ?? []), ["项目", "项目/旅行", "项目/旅行/住宿", "项目/会议"])
        XCTAssertEqual(lib.groups(order: .hierarchy).map(\.id), ["项目", ""])
        XCTAssertTrue(lib.groups(search: "没有这个标签").isEmpty)
    }

    func testInlineURLDoesNotSwallowClosingTickAndNextLinePreservesOffsets() throws {
        let preamble = "🍌🎨 #图画\r\n👨‍👩‍👦 `https://example.invalid/#链接`"
        let source = [note(preamble + " ＃散步 [[摄影|作品]]\n#cafe\u{301}")]
        XCTAssertEqual(source[0].tags, ["图画", "散步", "café"])
        let result = try TagLibrary(entries: source).applying(.removeTag, to: "散步", current: source)
        XCTAssertEqual(result[0].text, preamble + " [[摄影|作品]]\n#cafe\u{301}")
    }

    func testLongUnfinishedLinkStillFindsFollowingMarkers() {
        let text = String(repeating: "[", count: 24_000) + " #可见 [[作品|别名]]"
        XCTAssertEqual(note(text).linkedTopics, ["作品", "可见"])
    }

    func testExactTagRemovalPreservesOtherOccurrencesAndMetadata() throws {
        var tagged = note("#旅行 吃饭 #旅行   读书 ＃旅行 [[旅行|心愿]] #旅行/住宿 #旅行箱")
        tagged.mood = "🙂"
        tagged.isStarred = true
        tagged.syncHistory = ["previous"]
        tagged.sourceID = "source"
        let source = [tagged, note("[[旅行]]"), note("#旅行", deleted: true), note("#旅行/住宿")]
        let changed = time.addingTimeInterval(50)
        let result = try TagLibrary(entries: source).applying(.removeTag, to: "旅行", current: source, now: changed)
        tagged.text = "吃饭   读书 [[旅行|心愿]] #旅行/住宿 #旅行箱"
        tagged.modifiedAt = changed
        XCTAssertEqual(result, [tagged] + source.dropFirst())
        XCTAssertEqual(result[0].topics, ["旅行"])
        XCTAssertEqual(result[0].tags, ["旅行/住宿", "旅行箱"])
    }

    func testCodeEscapesURLsAndAliasesAreNotRemovableTags() throws {
        let protected = ##"""
        \#保留 \＃保留 普通词#保留
        [[读书|#保留]] [[#保留]] [链接](#保留) https://example.invalid/#保留
        `#保留` ``示例 ` #保留 ``
        `跨行
        #保留`
        ````swift
        #保留
        ```
        #保留
        ````
        ~~~
        #保留
        ~~~
            #保留
        """##
        let source = [note(protected + "\r\n🍌 #保留\r\n#别的")]
        XCTAssertEqual(source[0].tags, ["保留", "别的"])
        let result = try TagLibrary(entries: source).applying(.removeTag, to: "保留", current: source)
        XCTAssertEqual(result.first?.text, protected + "\r\n🍌\r\n#别的")
        XCTAssertEqual(result.first?.tags, ["别的"])
    }

    func testTagOnlyRecordIsRetainedAndDoubleEscapesAreLiteral() throws {
        let source = [note("#记录 ＃记录"), note(##"\\#记录"##)]
        let result = try TagLibrary(entries: source).applying(.removeTag, to: "记录", current: source)
        XCTAssertEqual(result.map(\.text), ["", #"\\"#])
        XCTAssertTrue(result.allSatisfy { $0.deletedAt == nil })
        XCTAssertEqual(result.map(\.id), source.map(\.id))
    }

    func testTrashOnlyMovesExactReferencesAndIsReversible() throws {
        let source = [note("文字 #A"), note("[[A|别名]]"), note("#A/子项"), note(##"\#A"##),
                      note("`#A`"), note("#AB"), note("#A", deleted: true)]
        let stamp = time.addingTimeInterval(100)
        let result = try TagLibrary(entries: source).applying(.trash, to: "A", current: source, now: stamp)
        XCTAssertEqual(result.map(\.text), source.map(\.text))
        XCTAssertEqual(result.map(\.id), source.map(\.id))
        XCTAssertEqual(result.prefix(2).map(\.deletedAt), [stamp, stamp])
        XCTAssertEqual(result.prefix(2).map(\.modifiedAt), [stamp, stamp])
        XCTAssertEqual(result.dropFirst(2), source.dropFirst(2))
    }

    func testStaleSnapshotOrLinkOnlyCannotRemoveTags() {
        let source = [note("[[名字]]"), note("#标签")]
        let lib = TagLibrary(entries: source)
        XCTAssertThrowsError(try lib.applying(.removeTag, to: "名字", current: source))
        XCTAssertThrowsError(try lib.applying(.trash, to: "不存在", current: source))
        var changed = source
        changed[1].text = "更新正文 #标签"
        for current in [changed, source + [note("#标签")], source.reversed().map { $0 }] {
            XCTAssertThrowsError(try lib.applying(.trash, to: "标签", current: current)) { error in
                guard case TagLibrary.ChangeError.stale = error else { return XCTFail("Expected stale snapshot") }
            }
        }
    }

    func testManyTopicsCountOnceAndPreserveOrderAfterBatch() throws {
        let source = (0..<1200).map { note("#项目/编号\($0) #同名 [[同名]]") }
        let index = TagLibrary(entries: source)
        XCTAssertEqual(index.topics.count, 1201)
        XCTAssertEqual(index.topics.first?.count, 1200)
        let result = try index.applying(.removeTag, to: "同名", current: source)
        XCTAssertEqual(result.map(\.id), source.map(\.id))
        XCTAssertEqual(result.last?.text, "#项目/编号1199 [[同名]]")
    }

    func testUnpairedTicksCannotHideSubsequentTags() throws {
        let rows = [note("输入一个 ` 字符 #可见\r\n``#示例`` #下文")]
        XCTAssertEqual(rows[0].tags, ["可见", "下文"])
        let changed = try TagLibrary(entries: rows).applying(.removeTag, to: "下文", current: rows)
        XCTAssertEqual(changed[0].text, "输入一个 ` 字符 #可见\r\n``#示例``")
    }

    func testRemovingTagKeepsNestedParenthesesInMarkdownLink() throws {
        let link = "[参考](https://example.org/Topic_(area)#章节)"
        let rows = [note(link + " #章节")]
        let changed = try TagLibrary(entries: rows).applying(.removeTag, to: "章节", current: rows)
        XCTAssertEqual(changed[0].text, link)
        XCTAssertTrue(changed[0].tags.isEmpty)
    }
}
