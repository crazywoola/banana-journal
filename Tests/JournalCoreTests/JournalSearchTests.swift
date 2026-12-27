import SQLite3
import XCTest
@testable import JournalCore

final class JournalSearchTests: XCTestCase {
    private var directory: URL!
    private var database: JournalDatabase!
    private var url: URL { directory.appendingPathComponent("Journal.sqlite") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try JournalDatabase(url: url)
    }

    override func tearDownWithError() throws {
        database = nil
        if let directory { try FileManager.default.removeItem(at: directory) }
    }

    private func note(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-12-27", text: text)
    }

    func testChineseSubstringsAndLiteralMarkup() throws {
        let a = note("工作结束，第一次去东京。[[散步]] 🍌")
        let b = note("东京不在京东。今天看了两本书。")
        let c = note("从京城向东出发。")
        try database.update([a, b, c])
        XCTAssertEqual(try database.search("东"), [a.id, b.id, c.id])
        XCTAssertEqual(try database.search("东京"), [a.id, b.id])
        XCTAssertEqual(try database.search("去东京"), [a.id])
        XCTAssertEqual(try database.search("京东"), [b.id])
        XCTAssertEqual(try database.search("🍌"), [a.id])
        XCTAssertEqual(try database.search("[[散步]]"), [a.id])
        XCTAssertEqual(try database.search(" \n "), [a.id, b.id, c.id])
    }

    func testCaseAccentWidthAndMultipleTerms() throws {
        let a = note("SwiftUI Café 读书")
        let b = note("ＳｗｉｆｔＵＩ 札记")
        let c = note("Cafe 手记")
        try database.update([a, b, c])
        XCTAssertEqual(try database.search("swiftui"), [a.id, b.id])
        XCTAssertEqual(try database.search("ＣＡＦＥ"), [a.id, c.id])
        XCTAssertEqual(try database.search("  阅读 \t SwiftUI "), [])
        XCTAssertEqual(try database.search("书\nCafe\t Swi FTUI "), [a.id])
        XCTAssertEqual(try database.search("札记 ＳＷＩＦＴ"), [b.id])
    }

    func testSyntaxIsAlwaysLiteral() throws {
        let a = note(#"这里有 "引号" * (a) OR body:text #主题 _% ' ;"#)
        let b = note("这里也有 text")
        try database.update([a, b])
        for term in ["\"", "\"引号\"", "*", "(a)", "OR", "body:text", "#主题", "_%", "'", ";"] {
            XCTAssertEqual(try database.search(term), [a.id], term)
        }
        XCTAssertEqual(try database.search("text OR 不存在"), [])
        XCTAssertEqual(try database.search("'; DROP TABLE entries; --"), [])
        XCTAssertEqual(try database.search("text"), [a.id, b.id])
    }

    func testIncrementalEditsDeletionAndRebuild() throws {
        var a = note("旧日")
        var b = note("回收站内容")
        b.deletedAt = Date()
        try database.update([a, b])
        XCTAssertEqual(try database.search("回收站"), [b.id])
        a.text = "新期望"
        a.modifiedAt = a.modifiedAt.addingTimeInterval(1)
        try database.update([a])
        XCTAssertEqual(try database.search("旧日"), [])
        XCTAssertEqual(try database.search("回收站"), [])
        XCTAssertEqual(try database.search("新期望"), [a.id])

        database = nil
        database = try JournalDatabase(url: url)
        XCTAssertEqual(try database.search("新期望"), [a.id])
        try database.update([b], rebuild: true)
        XCTAssertEqual(try database.search("新期望"), [])
        XCTAssertEqual(try database.search("回收站"), [b.id])
    }

    func testMissingSearchTablesRepopulatedFromRecords() throws {
        XCTAssertEqual(try database.search("刚创建"), [])
        let note = note("索引重建")
        try database.update([note])
        XCTAssertEqual(sqlite3_exec(database.db, "DROP TABLE search_grams", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try database.search("重建"), [note.id])
        XCTAssertEqual(sqlite3_exec(database.db, "DROP TABLE search_ids", nil, nil, nil), SQLITE_OK)
        try database.update([note])
        XCTAssertEqual(try database.search("索引重建"), [note.id])
    }

    func testReopenRepairsPartialSearchIndex() throws {
        let rows = [note("会议内容"), note("明天计划")]
        try database.update(rows)
        XCTAssertEqual(sqlite3_exec(database.db, "DELETE FROM search_grams WHERE rowid=1", nil, nil, nil), SQLITE_OK)
        database = nil
        database = try JournalDatabase(url: url)
        try database.update(rows)
        XCTAssertEqual(try database.search("会议"), [rows[0].id])
        XCTAssertEqual(try database.search("明天"), [rows[1].id])
    }
}
