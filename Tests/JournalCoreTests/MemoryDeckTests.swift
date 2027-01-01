import XCTest
@testable import JournalCore

final class MemoryDeckTests: XCTestCase {
    private let today = "2028-02-29"

    func testLeapDayFirstThenEveryOlderEntryOnce() throws {
        let anniversary = JournalEntry(day: "2024-02-29", text: "河岸")
        let early = JournalEntry(day: "2023-02-28", text: "候鸟")
        let recent = JournalEntry(day: "2028-02-28", text: "日落")
        let entries = [
            early, recent, anniversary, early,
            JournalEntry(day: today, text: "今天"),
            JournalEntry(day: "2028-03-01", text: "还没到"),
            JournalEntry(day: "2020-02-29", text: "已删除", deletedAt: Date()),
            JournalEntry(day: "2027-02-29", text: "无效日期"),
            JournalEntry(day: "2027-02-28", text: "  \n")
        ]
        var deck = try MemoryDeck(entries: entries, today: today)
        XCTAssertEqual(deck.current, anniversary.id)
        XCTAssertEqual(deck.count, 3)
        var ids = Set<UUID>()
        for _ in 0..<deck.count {
            XCTAssertTrue(ids.insert(try XCTUnwrap(deck.current)).inserted)
            deck.advance()
        }
        XCTAssertEqual(ids, [anniversary.id, early.id, recent.id])
        XCTAssertEqual(deck.current, anniversary.id)
    }

    func testNewLibraryAndMediaOnlyLetter() throws {
        var deck = try MemoryDeck(entries: [], today: today)
        deck.advance()
        XCTAssertNil(deck.current)
        let photo = try XCTUnwrap(JournalMedia(filename: UUID().uuidString + ".png"))
        let first = JournalEntry(day: today, text: "", media: [photo])
        deck = try MemoryDeck(entries: [first], today: today, previous: deck)
        deck.advance()
        XCTAssertEqual(deck.current, first.id)
        let older = JournalEntry(day: "2027-04-06", text: "原来是白鹭")
        deck = try MemoryDeck(entries: [older, first], today: today, previous: deck)
        XCTAssertEqual(deck.current, older.id)
        XCTAssertEqual(deck.count, 1)
    }

    func testLiveEditsPreservePositionAndTrashRemovesCurrentLetter() throws {
        var notes = (1...5).map { JournalEntry(day: "2027-04-0\($0)", text: "记录") }
        var deck = try MemoryDeck(entries: notes, today: today)
        deck.advance()
        let current = try XCTUnwrap(deck.current)
        let index = try XCTUnwrap(notes.firstIndex { $0.id == current })
        notes[index].text = "修改后"
        let updated = try MemoryDeck(entries: notes.reversed(), today: today, previous: deck)
        XCTAssertEqual(updated.current, current)
        XCTAssertEqual(updated.position, deck.position)
        notes[index].deletedAt = Date()
        deck = try MemoryDeck(entries: notes, today: today, previous: updated)
        XCTAssertEqual(deck.count, 4)
        for _ in 0..<deck.count {
            XCTAssertNotEqual(deck.current, current)
            deck.advance()
        }
    }
}
