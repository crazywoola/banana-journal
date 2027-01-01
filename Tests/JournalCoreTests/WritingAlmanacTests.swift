import XCTest
import JournalCore

final class WritingAlmanacTests: XCTestCase {
    func testFileDayAndNewestPreviewAreIndependentOfImportOrder() throws {
        let day = "2024-02-29"
        let early = JournalEntry(day: day, createdAt: Date(timeIntervalSince1970: 1), text: "早")
        let late = JournalEntry(day: day, createdAt: Date(timeIntervalSince1970: 2), text: "晚")
        let trashed = JournalEntry(day: "2018-01-01", text: "已移除", deletedAt: Date())
        let bad = JournalEntry(day: "2023-02-29", text: "日期无效")
        for notes in [[early, late], [late, early]] {
            let index = try WritingAlmanacIndex(entries: notes + [trashed, bad], today: "2025-01-01")
            XCTAssertEqual(index.years, [2024, 2025])
            XCTAssertEqual(index.year.number, 2024)
            XCTAssertEqual(index.year.entries, 2)
            XCTAssertEqual(index.year.writtenDays, 1)
            let month = try XCTUnwrap(index.year.preferredMonth(nil, today: "2025-01-01"))
            XCTAssertEqual(month.id, 2)
            XCTAssertEqual(month.offset, 3)
            XCTAssertEqual(month.days.count, 29)
            let choice = try XCTUnwrap(month.preferredDay(nil, today: "2025-01-01"))
            XCTAssertEqual(choice.id, day)
            XCTAssertEqual(choice.latestID, late.id)
        }
    }

    func testYearNavigationAndRememberedDay() throws {
        let today = "2027-06-20"
        let notes = ["2024-03-02", "2024-05-12", "2027-04-01"].map { JournalEntry(day: $0, text: "A") }
        var index = try WritingAlmanacIndex(entries: notes, today: today, selectedDay: "2024-03-01")
        XCTAssertEqual(index.year.number, 2024)
        XCTAssertEqual(index.year.months.flatMap(\.days).count, 366)
        let month = try XCTUnwrap(index.year.preferredMonth("2024-03-01", today: today))
        XCTAssertEqual(month.id, 3)
        XCTAssertEqual(month.preferredDay("2024-03-01", today: today)?.number, 1)
        index.show(2027)
        XCTAssertEqual(index.year.months.flatMap(\.days).count, 365)
        XCTAssertEqual(index.year.entries, 1)
        XCTAssertEqual(index.year.preferredMonth(nil, today: today)?.id, 4)
        index.show(2025)
        XCTAssertEqual(index.year.number, 2027)
        index.show(2024)
        XCTAssertEqual(index.year.entries, 2)
    }

    func testEmptyLibraryOpensTodayAndHasNoPreview() throws {
        let today = "2026-08-31"
        let index = try WritingAlmanacIndex(entries: [], today: today, selectedDay: "2020-07-02")
        XCTAssertEqual(index.years, [2026])
        XCTAssertEqual(index.year.writtenDays, 0)
        let month = try XCTUnwrap(index.year.preferredMonth(nil, today: today))
        XCTAssertEqual(month.id, 8)
        XCTAssertEqual(month.offset, 5)
        let day = try XCTUnwrap(month.preferredDay(nil, today: today))
        XCTAssertEqual(day.id, today)
        XCTAssertNil(day.latestID)
    }
}
