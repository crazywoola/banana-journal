import Foundation
import XCTest
@testable import JournalCore

final class FolderMarkdownBackupTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let mac = UUID()
    private let phone = UUID()
    private let day = "2026-09-21"
    private let time = Date(timeIntervalSince1970: 1_790_000_000)
    private let files = FileManager.default

    override func setUpWithError() throws {
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: folder)
    }

    private func database(_ id: UUID) -> URL {
        folder.appendingPathComponent("Database/journal-\(id.uuidString).sqlite")
    }

    private func pages(_ id: UUID) -> URL {
        folder.appendingPathComponent("Journals/\(id.uuidString)", isDirectory: true)
    }

    private func page(_ id: UUID, _ date: String? = nil) -> URL {
        pages(id).appendingPathComponent((date ?? day) + ".md")
    }

    private func entry(_ text: String, day date: String? = nil, offset: TimeInterval = 0) -> JournalEntry {
        let timestamp = time.addingTimeInterval(offset)
        return JournalEntry(day: date ?? day, createdAt: timestamp, modifiedAt: timestamp, text: text)
    }

    @discardableResult
    private func exchange(_ entries: [JournalEntry], _ replica: UUID) throws -> [JournalEntry] {
        try FolderSync.exchange(entries, in: folder, replica: replica).entries
    }

    private func fileID(_ url: URL) throws -> NSNumber {
        try XCTUnwrap(files.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)
    }

    func testEachReplicaBacksUpAllRowsAndOnlyLiveMarkdownInDescendingOrder() throws {
        let early = entry("**早安** #生活")
        let late = entry("晚风\n- [ ] 散步", offset: 1800)
        let other = entry("[[想法]]", day: "2026-09-20")
        var deleted = entry("已删除", offset: 300)
        deleted.deletedAt = time.addingTimeInterval(600)
        var emptyDay = entry("当天唯一的记录", day: "2026-09-19")
        emptyDay.deletedAt = time
        let saved = try exchange([early, deleted, other, late, emptyDay], mac)
        let macFiles = [database(mac), page(mac), page(mac, other.day)]
        let before = try macFiles.map(fileID)
        XCTAssertEqual(try exchange([], phone), saved)
        for replica in [mac, phone] {
            let snapshot = try Data(contentsOf: database(replica))
            XCTAssertTrue(snapshot.starts(with: "SQLite format 3\0".utf8))
            XCTAssertEqual(try JournalDatabase.decode(snapshot), saved)
            XCTAssertEqual(try Data(contentsOf: page(replica)), JournalMarkdownCodec.encode([late, early]))
            XCTAssertEqual(try Data(contentsOf: page(replica, other.day)), JournalMarkdownCodec.encode([other]))
            XCTAssertFalse(files.fileExists(atPath: page(replica, emptyDay.day).path))
        }
        let merged = try exchange(saved + [entry("手机新内容", offset: 2000)], phone)
        XCTAssertEqual(try macFiles.map(fileID), before)
        XCTAssertEqual(try Data(contentsOf: page(mac)), JournalMarkdownCodec.encode([late, early]))
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database(mac))), saved)
        XCTAssertEqual(try exchange(saved, mac), merged)
        XCTAssertEqual(try Data(contentsOf: page(mac)), try Data(contentsOf: page(phone)))
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database(mac))), merged)
    }

    func testNoOpLeavesFilesInPlaceAndMissingFilesAreRecreated() throws {
        let saved = try exchange([entry("不会丢失")], mac)
        try exchange([], phone)
        let paths = [page(mac), database(mac), page(phone), database(phone)]
        let before = try paths.map(fileID)
        try exchange(saved, mac)
        try exchange(saved, phone)
        XCTAssertEqual(try paths.map(fileID), before)

        try files.removeItem(at: page(mac))
        try exchange(saved, mac)
        XCTAssertEqual(try Data(contentsOf: page(mac)), JournalMarkdownCodec.encode(saved))
        try files.removeItem(at: database(phone))
        try exchange(saved, phone)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database(phone))), saved)
    }

    func testTrashRemovesOnlyTheOwnedUnmodifiedPage() throws {
        var record = try XCTUnwrap(exchange([entry("只删除这一天")], mac).first)
        let unrelated = [pages(mac).appendingPathComponent("说明.md"), page(mac, "2020-01-02")]
        let note = Data("第三方笔记".utf8)
        for url in unrelated { try note.write(to: url) }
        record.deletedAt = time.addingTimeInterval(100)
        record.modifiedAt = time.addingTimeInterval(100)
        let saved = try exchange([record], mac)
        XCTAssertFalse(files.fileExists(atPath: page(mac).path))
        XCTAssertNotNil(saved.first?.deletedAt)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database(mac))), saved)
        for url in unrelated { XCTAssertEqual(try Data(contentsOf: url), note) }
    }

    func testExternalEditsBlockBothReplacementAndCleanup() throws {
        let record = try XCTUnwrap(exchange([entry("原文")], mac).first)
        let external = Data("其他编辑器的改动".utf8)
        try external.write(to: page(mac))
        var edited = record
        edited.text = "应用内的改动"
        edited.modifiedAt.addTimeInterval(60)
        XCTAssertThrowsError(try exchange([edited], mac))
        XCTAssertEqual(try Data(contentsOf: page(mac)), external)
        var removed = record
        removed.deletedAt = time.addingTimeInterval(120)
        removed.modifiedAt = time.addingTimeInterval(120)
        XCTAssertThrowsError(try exchange([removed], mac))
        XCTAssertEqual(try Data(contentsOf: page(mac)), external)
    }

    func testLinkedPagesCannotRedirectUpdatesEvenWithIdenticalContents() throws {
        var edited = try XCTUnwrap(exchange([entry("保持不变")], mac).first)
        let original = try Data(contentsOf: page(mac))
        let outside = folder.appendingPathComponent("outside.md")
        try files.moveItem(at: page(mac), to: outside)
        edited.text = "不应写入外部"
        edited.modifiedAt.addTimeInterval(60)
        try files.createSymbolicLink(at: page(mac), withDestinationURL: outside)
        XCTAssertThrowsError(try exchange([edited], mac))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: page(mac).path), outside.path)
        XCTAssertEqual(try Data(contentsOf: outside), original)
        try files.removeItem(at: page(mac))
        try files.linkItem(at: outside, to: page(mac))
        XCTAssertThrowsError(try exchange([edited], mac))
        XCTAssertEqual(try fileID(page(mac)), try fileID(outside))
        XCTAssertEqual(try Data(contentsOf: outside), original)
    }

    func testInvalidDatabaseLeavesExistingMarkdownAlone() throws {
        var removed = try XCTUnwrap(exchange([entry("最后的正确版本")], mac).first)
        let previous = try Data(contentsOf: page(mac))
        let badData = Data("损坏的数据库".utf8)
        try badData.write(to: database(mac))
        removed.deletedAt = time.addingTimeInterval(60)
        removed.modifiedAt = time.addingTimeInterval(60)
        XCTAssertThrowsError(try exchange([removed], mac))
        XCTAssertEqual(try Data(contentsOf: page(mac)), previous)
        XCTAssertEqual(try Data(contentsOf: database(mac)), badData)
    }
}
