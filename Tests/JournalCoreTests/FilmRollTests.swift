import Foundation
import XCTest
import JournalCore

final class FilmRollTests: XCTestCase {
    let still = JournalMedia(filename: "\(UUID()).HEIC")!
    let clip = JournalMedia(filename: "\(UUID()).MOV")!

    func testOrdersByJournalDayThenCreationAndPreservesEverySource() throws {
        let first = JournalEntry(day: "2024-02-29", createdAt: .distantPast, text: "", media: [still, clip])
        let second = JournalEntry(day: first.day, createdAt: .distantFuture, text: "同行", media: [still])
        let latest = JournalEntry(day: "2025-01-01", createdAt: .distantPast, text: "", media: [clip])
        let previous = JournalEntry(day: "2024-02-27", createdAt: .distantFuture, text: "", media: [still])
        let index = try FilmRollIndex(entries: [first, previous, second, latest])
        XCTAssertEqual(index.months.map(\.id), ["2025-01", "2024-02"])
        let frames = try XCTUnwrap(index.months.last?.frames)
        XCTAssertEqual(frames.map(\.entryID), [second.id, first.id, first.id, previous.id])
        XCTAssertEqual(frames.map(\.media), [still, still, clip, still])
        XCTAssertEqual(frames.map(\.day), [first.day, first.day, first.day, previous.day])
    }

    func testFiltersOmitEmptyMonthsTextAndTrashWithoutAccessingDisk() throws {
        let entries = [
            JournalEntry(day: "2026-04-02", text: "", media: [still, clip], deletedAt: Date()),
            JournalEntry(day: "2026-03-01", text: "![文字](../Media/" + still.filename + ")"),
            JournalEntry(day: "2026-02-01", text: "", media: [still]),
            JournalEntry(day: "2026-01-01", text: "", media: [clip, still, clip])
        ]
        let video = try FilmRollIndex(entries: entries, filter: .videos)
        XCTAssertEqual(video.months.map(\.id), ["2026-01"])
        XCTAssertEqual(video.months.first?.frames.map(\.media), [clip, clip])
        let photo = try FilmRollIndex(entries: entries, filter: .photos)
        XCTAssertEqual(photo.months.map(\.id), ["2026-02", "2026-01"])
        XCTAssertEqual(photo.months.flatMap(\.frames).map(\.media), [still, still])
        XCTAssertTrue(try FilmRollIndex(entries: Array(entries.prefix(2))).months.isEmpty)
    }
}
