import XCTest
@testable import JournalCore

final class JournalReviewTests: XCTestCase {
    func testLargeExportBoundsProgressTrafficAndIncludesEveryBody() {
        let body = String(repeating: "🌿日记\n", count: 100)
        let entries = (0..<2_000).map { i in
            JournalEntry(day: "2026-07-08", createdAt: Date(timeIntervalSince1970: Double(i)),
                         text: body, sourceID: "logseq:test")
        }
        let samples = JournalProgressSamples()
        let output = JournalEntry.markdownExportData(entries) { samples.record($0, $1) }
        let expectedSize = "# 2026-07-08\n\n".utf8.count + entries.count * body.utf8.count
            + (entries.count - 1) * "\n\n---\n\n".utf8.count + 1
        XCTAssertEqual(output.count, expectedSize)
        let values = samples.values
        XCTAssertEqual(values.first, [0, entries.count])
        XCTAssertEqual(values.last, [entries.count, entries.count])
        XCTAssertGreaterThan(values.count, 2)
        XCTAssertLessThanOrEqual(values.count, 101)
        XCTAssertTrue(zip(values, values.dropFirst()).allSatisfy { $0[0] < $1[0] })
    }

    func testWeekUsesSevenLocalDaysAndIgnoresCodeTrashAndFuture() throws {
        let now = try XCTUnwrap(CalendarDay.date("2026-01-02"))
        let week = WeekReview(entries: [
            JournalEntry(day: "2025-12-26", text: "过期 #不会出现"),
            JournalEntry(day: "2025-12-27", text: "[[阅读]] #假期\n- [ ] 还书"),
            JournalEntry(day: "2026-01-01", text: "#阅读\n~~~\n- [ ] 示例\n~~~"),
            JournalEntry(day: "2026-01-01", text: "- [x] 完成任务"),
            JournalEntry(day: "2026-01-02", text: "已删 #无", deletedAt: now),
            JournalEntry(day: "2026-01-03", text: "未来 #不会出现")
        ], now: now)
        XCTAssertEqual(week.total, 3)
        XCTAssertEqual(week.days.map(\.count), [1, 0, 0, 0, 0, 2, 0])
        XCTAssertEqual(week.topics, ["阅读", "假期"])
        XCTAssertEqual(week.pending, 1)
        XCTAssertTrue(week.writingPrompt.contains("[[阅读]]"))
    }

    func testPortableExportContainsNoInternalData() {
        let entry = JournalEntry(day: "2025-08-08", text: "**一个想法** [[观察]]\n#散步", mood: "🌿", isStarred: true, sourceID: "secret-source")
        let output = JournalEntry.markdownExport([entry, JournalEntry(day: "2025-08-01", text: "已删除", deletedAt: Date())])
        XCTAssertEqual(output, "# 2025-08-08\n\n🌿  ★\n\n**一个想法** [[观察]]\n#散步\n")
    }

    func testMarkdownExportBytesAndProgressCountOnlyLiveEntries() throws {
        let noon = try XCTUnwrap(CalendarDay.date("2025-08-08"))
        let entries = [
            JournalEntry(day: "2025-08-07", text: "Cafe\u{301}\n🍌", sourceID: "imported"),
            JournalEntry(day: "2025-08-08", createdAt: noon, text: "第一行\r\n第二行", mood: "🌱", isStarred: true),
            JournalEntry(day: "2025-08-09", text: "已删除", deletedAt: noon),
            JournalEntry(day: "2025-08-08", createdAt: noon.addingTimeInterval(60), text: "[[散步]]")
        ]
        let samples = JournalProgressSamples()
        let data = JournalEntry.markdownExportData(entries) { samples.record($0, $1) }
        let expected = "# 2025-08-08\n\n12:01\n\n[[散步]]\n\n---\n\n12:00  🌱  ★\n\n第一行\r\n第二行"
            + "\n\n# 2025-08-07\n\nCafe\u{301}\n🍌\n"
        XCTAssertEqual(data, Data(expected.utf8))
        XCTAssertEqual(data, Data(JournalEntry.markdownExport(entries).utf8))
        XCTAssertEqual(samples.values.first, [0, 3])
        XCTAssertEqual(samples.values.last, [3, 3])
    }

    func testEmptyMarkdownExportHasOneLineFeedAndOneProgressSample() {
        let samples = JournalProgressSamples()
        let data = JournalEntry.markdownExportData([]) { samples.record($0, $1) }
        XCTAssertEqual(data, Data([0x0A]))
        XCTAssertEqual(samples.values, [[0, 0]])
    }

    func testLongJournalStillAppearsInTaskReview() {
        for prefix in [String(repeating: "日记\n", count: 410), String(repeating: "語", count: 11_000)] {
            let sample = JournalEntry(day: "2026-02-12", text: prefix + "\n~~~\n- [ ] 示例\n~~~\n1. [ ] 仍需处理")
            XCTAssertTrue(sample.hasOpenTasks)
            XCTAssertFalse(JournalEntry(day: sample.day, text: prefix + "\n~~~\n- [ ] 示例\n~~~\n1. [x] 已处理").hasOpenTasks)
            XCTAssertEqual(MarkdownPreview.blocks(sample.text).map(\.kind), [.prose])
        }
    }
}
