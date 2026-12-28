import Foundation
import XCTest
@testable import JournalCore

final class JournalProgressSamples: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = [[Int]]()
    var values: [[Int]] { lock.withLock { storage } }
    func record(_ done: Int, _ total: Int) { lock.withLock { storage.append([done, total]) } }
}

final class JournalDiskTests: XCTestCase {
    private var disk: JournalDisk!

    override func setUp() {
        disk = JournalDisk(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: disk.directory)
    }

    func testFreshInstallAndIndependentDraft() throws {
        XCTAssertEqual(try disk.load(), [])
        var draft = try disk.loadDraft()
        XCTAssertTrue(draft.text.isEmpty)
        draft.day = "2024-02-29"
        draft.text = "一行🌱\n下一行"
        draft.mood = "😌"
        try disk.saveDraft(draft)
        XCTAssertEqual(try disk.loadDraft(), draft)
        XCTAssertEqual(try disk.load(), [])
        let note = JournalEntry(id: draft.id, day: draft.day!, text: draft.text, mood: draft.mood)
        try disk.save([note])
        let restarted = JournalDisk(directory: disk.directory)
        XCTAssertEqual(try restarted.load(), [note])
        XCTAssertEqual(try restarted.loadDraft().id, note.id)
    }

    func testLegacyDraftWithoutInlineEditStillLoads() throws {
        try disk.save([])
        let id = UUID()
        let legacy = #"{"id":"\#(id.uuidString)","text":"旧草稿","day":"2024-02-29"}"#
        try Data(legacy.utf8).write(to: disk.directory.appendingPathComponent("Draft.json"))
        let draft = try disk.loadDraft()
        XCTAssertEqual(draft.id, id)
        XCTAssertEqual(draft.text, "旧草稿")
        XCTAssertNil(draft.edit)
    }

    func testInlineEditAndNewDraftRecoverTogetherWithoutChangingOriginal() throws {
        let original = JournalEntry(day: "2024-03-01", text: "原文", mood: "🙂")
        try disk.save([original])
        var draft = JournalDraft()
        draft.text = "另一条还在写"
        draft.edit = original
        draft.edit?.text = "修改\n🌱"
        draft.edit?.mood = "😌"
        try disk.saveDraft(draft)

        let reopened = JournalDisk(directory: disk.directory)
        XCTAssertEqual(try reopened.loadDraft(), draft)
        XCTAssertEqual(try reopened.load(), [original])
        draft.edit = nil
        try reopened.saveDraft(draft)
        XCTAssertEqual(try disk.loadDraft(), draft)
        XCTAssertEqual(try disk.load(), [original])
    }

    func testPreservingBrokenDraftKeepsEveryOriginalAndAllowsNewWrites() throws {
        let original = JournalEntry(day: "2024-03-01", text: "保留这条")
        try disk.save([original])
        let file = disk.directory.appendingPathComponent("Draft.json")
        var invalid = JournalDraft()
        invalid.day = "2024-02-30"
        let damaged = [Data("{".utf8), try JSONEncoder().encode(invalid)]
        for bytes in damaged {
            try bytes.write(to: file)
            XCTAssertThrowsError(try disk.loadDraft())
            try disk.preserveBrokenDraft()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(try disk.loadDraft().text.isEmpty)
            XCTAssertEqual(try disk.load(), [original])
        }
        var replacement = JournalDraft()
        replacement.text = "新草稿"
        try disk.saveDraft(replacement)
        XCTAssertEqual(try disk.loadDraft(), replacement)
        let preserved = try FileManager.default.contentsOfDirectory(at: disk.directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Draft.json.damaged-") }
        XCTAssertEqual(preserved.count, damaged.count)
        XCTAssertEqual(try Set(preserved.map { try Data(contentsOf: $0) }), Set(damaged))
    }

    func testDraftsStayLocalAcrossBackupAndTwoWayFolderSync() throws {
        let original = JournalEntry(day: "2024-03-01", text: "已保存")
        try disk.save([original])
        var draft = JournalDraft()
        draft.text = "unsent-composer"
        draft.edit = original
        draft.edit?.text = "unsent-inline"
        try disk.saveDraft(draft)

        let mac = UUID(), phone = UUID()
        let backup = try JournalDisk.encode(disk.load())
        let first = try FolderSync.exchange(disk.load(), in: disk.directory, replica: mac)
        let snapshot = disk.directory.appendingPathComponent("Database/journal-\(mac.uuidString).sqlite")
        for data in [backup, try Data(contentsOf: snapshot)] {
            XCTAssertNil(data.range(of: Data("unsent-".utf8)))
            XCTAssertEqual(try JournalDatabase.decode(data).map(\.text), [original.text])
        }
        var remote = try XCTUnwrap(FolderSync.exchange([], in: disk.directory, replica: phone).entries.first)
        remote.text = "来自手机"
        remote.modifiedAt.addTimeInterval(1)
        _ = try FolderSync.exchange([remote], in: disk.directory, replica: phone)
        let received = try FolderSync.exchange(first.entries, in: disk.directory, replica: mac)
        try disk.save(received.entries)
        XCTAssertEqual(try disk.load().map(\.text), [remote.text])
        XCTAssertEqual(try disk.loadDraft(), draft)
    }

    func testInvalidReplacementDoesNotDestroyExistingNotes() throws {
        let entry = JournalEntry(day: "2024-02-29", text: "**hi**", isStarred: true)
        try disk.save([entry])
        XCTAssertThrowsError(try disk.save([entry, entry]))
        XCTAssertThrowsError(try disk.save([JournalEntry(day: "2023-02-29", text: "bad")]))
        XCTAssertEqual(try disk.load(), [entry])
        XCTAssertThrowsError(try JournalDisk.decode(Data(#"{"version":2,"entries":[]}"#.utf8)))
        XCTAssertThrowsError(try JournalDisk.decode(Data()))
    }

    func testBackupsPreserveDeletionAndLineage() throws {
        var entry = JournalEntry(day: "2023-01-01", text: "🍎", deletedAt: Date(), sourceID: "old")
        entry.syncHistory = ["first", "second"]
        let data = try JournalDisk.encode([entry])
        XCTAssertEqual(try JournalDisk.decode(data), [entry])
    }

    func testWeekStartsOnMondayAndDateKeysRoundTrip() throws {
        let date = try XCTUnwrap(CalendarDay.date("2024-02-29"))
        let grid = CalendarDay.monthGrid(containing: date)
        XCTAssertEqual(grid.prefix(while: { $0 == nil }).count, 3)
        XCTAssertEqual(grid.compactMap { $0 }.count, 29)
        XCTAssertEqual(grid.compactMap { $0 }.last.map(CalendarDay.key), "2024-02-29")
        XCTAssertNil(CalendarDay.date("2025-02-29"))
        XCTAssertNil(CalendarDay.date("2010-9-1"))
    }

    func testSchedulingGridKeepsSixWeeksAcrossMonthBoundaries() throws {
        for (day, first, last) in [("2026-12-28", "2026-11-30", "2027-01-10"),
                                   ("2024-02-29", "2024-01-29", "2024-03-10"),
                                   ("2026-08-31", "2026-07-27", "2026-09-06")] {
            let month = try XCTUnwrap(CalendarDay.date(day))
            let dates = CalendarDay.monthGrid(containing: month, includeAdjacentDays: true)
                .compactMap { $0 }.map(CalendarDay.key)
            XCTAssertEqual(dates.first, first)
            XCTAssertEqual(dates.last, last)
            XCTAssertEqual(Set(dates).count, 42)
            XCTAssertTrue(dates.contains(day))
        }
    }

    func testTagSyntax() {
        let item = JournalEntry(day: "2025-08-01", text: "# 散步 #公园 ＃计划/明天 #公园 word#fragment \u{60}#忽略\u{60}")
        XCTAssertEqual(item.tags, ["公园", "计划/明天"])
    }
}
