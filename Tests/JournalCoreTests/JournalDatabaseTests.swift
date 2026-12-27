import Foundation
import SQLite3
import XCTest
@testable import JournalCore

final class JournalDatabaseTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { root.appendingPathComponent("cache.sqlite") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func sample() -> [JournalEntry] {
        var row = JournalEntry(day: "2024-02-29", createdAt: Date(timeIntervalSinceReferenceDate: 42),
                               text: "今天🍌\n#出门 [[春天]]\n'\0尾巴", mood: "😊", isStarred: true,
                               sourceID: "source", sourceHash: "old")
        row.syncHistory = ["h1", "h2"]
        let other = JournalEntry(day: "2024-03-01", text: "", deletedAt: Date())
        return [row, other]
    }

    private func strings(_ database: JournalDatabase, _ sql: String) throws -> [String] {
        let query = try DatabaseStatement(database.db, sql)
        var values = [String]()
        while try query.next() { values.append(try query.required(0)) }
        return values
    }

    func testStandaloneDatabasePreservesEverythingAndDoesNotShipSearchCache() throws {
        let entries = sample()
        let data = try JournalDatabase.encode(entries)
        XCTAssertTrue(data.starts(with: "SQLite format 3\0".utf8))
        XCTAssertEqual(try JournalDatabase.decode(data), entries)
        XCTAssertEqual(try JournalDatabase.decode(JournalDatabase.encode([])), [])
        try data.write(to: url)
        let opened = try JournalDatabase(url: url)
        XCTAssertEqual(try strings(opened, "SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name"), ["entries", "topics"])
        XCTAssertEqual(try Set(strings(opened, "SELECT topic FROM topics")), ["出门", "春天"])
        XCTAssertEqual(try strings(opened, "SELECT name FROM sqlite_schema WHERE name='entries_day'"), ["entries_day"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + "-wal"))
        try opened.update(entries)
        XCTAssertEqual(try strings(opened, "SELECT name FROM sqlite_schema WHERE name='search_ids'"), ["search_ids"])
    }

    func testLegacyJSONAndIntegrityChecks() throws {
        let entries = sample()
        XCTAssertEqual(try JournalDatabase.decode(JournalDisk.encode(entries)), entries)
        XCTAssertThrowsError(try JournalDatabase.encode([entries[0], entries[0]]))
        let valid = try JournalDatabase.encode(entries)
        XCTAssertThrowsError(try JournalDatabase.decode(valid.dropLast(4096)))
        XCTAssertThrowsError(try JournalDatabase.decode(Data("SQLite format 3\0".utf8)))
        XCTAssertThrowsError(try JournalDatabase.decode(Data("no database".utf8)))
        try valid.write(to: url)
        let opened = try JournalDatabase(url: url)
        try DatabaseStatement(opened.db, "PRAGMA user_version=17").run([])
        XCTAssertThrowsError(try JournalDatabase.decode(Data(contentsOf: url)))
        try DatabaseStatement(opened.db, "PRAGMA user_version=1").run([])
        try DatabaseStatement(opened.db, "PRAGMA application_id=0").run([])
        XCTAssertThrowsError(try JournalDatabase.decode(Data(contentsOf: url)))
    }

    func testIncrementalUpsertsAndDeletionDoNotRewriteUnchangedRows() throws {
        let database = try JournalDatabase(url: url)
        var rows = sample()
        try database.update(rows)
        let previous = sqlite3_total_changes(database.db)
        try database.update(rows)
        XCTAssertEqual(sqlite3_total_changes(database.db), previous)
        rows[0].isStarred.toggle()
        try database.update(rows)
        XCTAssertEqual(sqlite3_total_changes(database.db), previous + 1)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: url)), rows)
        rows[0].text = "#火车"
        rows.removeLast()
        try database.update(rows)
        XCTAssertEqual(try strings(database, "SELECT topic FROM topics"), ["火车"])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: url)), rows)
        try database.update(rows, rebuild: true)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: url)), rows)
        try database.update([])
        XCTAssertEqual(try strings(database, "SELECT topic FROM topics"), [])
    }

    func testMovingToTrashDropsActiveTopicsAndRestoringReindexesThem() throws {
        let database = try JournalDatabase(url: url)
        var rows = sample()
        try database.update(rows)
        rows[0].deletedAt = Date()
        try database.update(rows)
        XCTAssertEqual(try strings(database, "SELECT topic FROM topics"), [])
        XCTAssertEqual(try database.search("出门"), [rows[0].id])
        rows[0].deletedAt = nil
        try database.update(rows)
        XCTAssertEqual(try Set(strings(database, "SELECT topic FROM topics")), ["出门", "春天"])
    }

    func testFailedBatchRollsBackEntriesTopicsAndIndex() throws {
        let database = try JournalDatabase(url: url)
        let original = sample()
        try database.update(original)
        var invalid = original
        invalid[0].text = "#未保存"
        invalid[1].createdAt = Date(timeIntervalSinceReferenceDate: .infinity)
        XCTAssertThrowsError(try database.update(invalid))
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: url)), original)
        XCTAssertEqual(try Set(strings(database, "SELECT topic FROM topics")), ["出门", "春天"])
        try database.update(original)
    }

    func testCorruptIndexCanBeRebuiltWithoutChangingSourceMarkdown() throws {
        let disk = JournalDisk(directory: root)
        let rows = sample()
        try disk.save(rows)
        let day = disk.markdownDirectory.appendingPathComponent("2024-02-29.md")
        let original = try Data(contentsOf: day)
        let damaged = Data("damaged".utf8)
        try damaged.write(to: url)
        XCTAssertThrowsError(try JournalDatabase(url: url))
        XCTAssertThrowsError(try JournalDatabase.rebuild(at: url, entries: [rows[0], rows[0]]))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        let db = try JournalDatabase.rebuild(at: url, entries: disk.load())
        XCTAssertEqual(try strings(db, "SELECT day FROM entries ORDER BY day"), ["2024-02-29", "2024-03-01"])
        XCTAssertEqual(try Data(contentsOf: day), original)
        XCTAssertThrowsError(try JournalDatabase.rebuild(at: day, entries: rows))
        XCTAssertEqual(try disk.load(), rows)
    }

    func testRejectsLinkedDatabaseAndSidecar() throws {
        let external = root.appendingPathComponent("other")
        let data = Data("preserve".utf8)
        try data.write(to: external)
        for file in [url, URL(fileURLWithPath: url.path + "-journal")] {
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: external)
            XCTAssertThrowsError(try JournalDatabase(url: url))
            XCTAssertThrowsError(try JournalDatabase.rebuild(at: url, entries: sample()))
            try FileManager.default.removeItem(at: file)
        }
        XCTAssertEqual(try Data(contentsOf: external), data)
    }

    func testIncrementalIndexRechecksCacheAfterAnotherHandleCommits() throws {
        let first = try JournalDatabase(url: url)
        let original = sample()
        try first.update(original)
        let second = try JournalDatabase(url: url)
        try second.update([JournalEntry(day: "2024-02-29", text: "临时记录")])
        try first.update(original)
        XCTAssertEqual(try first.search("临时记录"), [])
        XCTAssertEqual(try first.search("出门"), [original[0].id])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: url)), original)
    }
}
