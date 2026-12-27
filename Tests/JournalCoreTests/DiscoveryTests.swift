import XCTest
@testable import JournalCore

final class DiscoveryTests: XCTestCase {
    private func note(_ day: String, _ text: String, mood: String? = nil) -> JournalEntry {
        JournalEntry(day: day, text: text, mood: mood)
    }

    func testTopicJoinsTagsAndAliasesAcrossLeapDay() throws {
        let older = note("2024-02-28", "河边跑了两公里 #跑步")
        let recent = note("2024-03-01", "报名了 [[跑步|下一场]]，周末去训练")
        let group = try XCTUnwrap(Discovery(entries: [recent, older]).groups.first)
        XCTAssertEqual(group.kind, .topic)
        XCTAssertEqual(group.title, "跑步")
        XCTAssertEqual(group.spanDays, 2)
        XCTAssertEqual(group.entries, [older, recent])
        XCTAssertNoThrow(try JournalInsights.preview(group.entries))
    }

    func testRepeatedWordWithoutExplicitLinksAndCodeIsIgnored() throws {
        let one = note("2025-03-04", "今天刚学 SwiftUI\n```md\n#例子 [[测试]]\n```")
        let two = note("2025-03-11", "swiftui 调试 `#例子 [[测试]]`")
        let groups = try Discovery(entries: [one, two]).groups
        XCTAssertEqual(groups.first?.kind, .word)
        XCTAssertEqual(groups.first?.title, "swiftui")
        XCTAssertFalse(groups.contains { $0.kind == .topic })
    }

    func testMoodAndTimelineAreHonestFallbacks() throws {
        let a = note("2025-01-01", "朝阳", mood: "😄")
        let b = note("2025-01-03", "小猫", mood: "😄")
        let c = note("2025-01-04", "落叶")
        XCTAssertEqual(try Discovery(entries: [a, b]).groups.first?.kind, .mood)
        let result = try Discovery(entries: [a, c])
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.kind, .timeline)
        XCTAssertEqual(result.groups.first?.spanDays, 3)
    }

    func testExcludesTrashAndDeduplicatesIDsAndGroups() throws {
        let first = note("2025-01-01", " #春天 #绿色")
        let second = note("2025-01-02", " [[春天]] #绿色")
        var secret = note("2025-02-02", "不该出现 #春天")
        secret.deletedAt = Date()
        XCTAssertTrue(try Discovery(entries: [first, secret, first]).page(0).isEmpty)
        let result = try Discovery(entries: [first, second, first, secret])
        XCTAssertEqual(result.entryCount, 2)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.entries, [first, second])
    }

    func testRotationDoesNotRepeatTheSameFirstGroup() throws {
        let notes = ["露营", "露营", "市集", "市集", "美术", "美术", "庭院", "庭院"].enumerated().map { i, tag in
            note("2025-03-0\(i + 1)", "#\(tag) \(i)")
        }
        let result = try Discovery(entries: notes)
        let reversed = try Discovery(entries: notes.reversed())
        XCTAssertEqual(result.groups.map(\.id), reversed.groups.map(\.id))
        XCTAssertEqual(result.page(0).count, 2)
        XCTAssertTrue(Set(result.page(0).map(\.id)).isDisjoint(with: Set(result.page(1).map(\.id))))
        XCTAssertEqual(result.page(0).map(\.id), result.page(2).map(\.id))
    }

    func testThousandsOfEntriesUseBoundedRepresentativeGroups() throws {
        let notes = (0..<3_000).map { i in
            note(i == 0 ? "2025-01-01" : "2025-11-29", "第\(i)页 #自然 #索引\(i % 100)")
        }
        let result = try Discovery(entries: notes)
        XCTAssertEqual(result.entryCount, notes.count)
        XCTAssertLessThanOrEqual(result.groups.count, 24)
        XCTAssertTrue(result.groups.allSatisfy { (2...3).contains($0.entries.count) })
        XCTAssertTrue(result.groups.contains { $0.title == "自然" && $0.entries.first?.id == notes[0].id })
    }

    func testCancelledScanDoesNotReturnPartialSuggestions() async throws {
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try Discovery(entries: [])
        }
        do {
            _ = try await job.value
            XCTFail("应取消索引")
        } catch is CancellationError {}
    }
}
