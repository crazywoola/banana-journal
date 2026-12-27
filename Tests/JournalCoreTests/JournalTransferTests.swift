import Foundation
import XCTest
@testable import JournalCore

final class JournalTransferTests: XCTestCase {
    func testImportDatabaseIntoMarkdownAndRebuildLocalSearch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let disk = JournalDisk(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let prior = JournalEntry(day: "2025-02-05", text: "Mac 上的旧日记 #散步")
        try disk.save([prior])
        let phone = JournalEntry(day: "2025-02-05", text: "iPhone 上的日记 [[花园]]", mood: "😌", isStarred: true)
        let snapshot = try JournalDatabase.encode([phone])
        XCTAssertTrue(snapshot.starts(with: Data("SQLite format 3\u{0}".utf8)))
        let incoming = try JournalDatabase.decode(snapshot)
        let review = try JournalTransfer(existing: disk.load(), incoming: incoming)
        XCTAssertEqual(review.additions.map(\.id), [phone.id])
        XCTAssertTrue(review.replacements.isEmpty)
        try disk.save([prior] + review.additions)
        let loaded = try JournalDisk(directory: root).load()
        let page = disk.markdownDirectory.appendingPathComponent("2025-02-05.md")
        let text = try String(contentsOf: page, encoding: .utf8)
        XCTAssertTrue(text.contains(prior.text))
        XCTAssertTrue(text.contains(phone.text))
        XCTAssertEqual(loaded.first { $0.id == phone.id }?.mood, "😌")
        let database = try JournalDatabase.rebuild(at: root.appendingPathComponent("Journal.sqlite"), entries: loaded)
        XCTAssertEqual(try database.search("花"), [phone.id])
        XCTAssertEqual(try database.search("散步 mac"), [prior.id])
        let again = try JournalTransfer(existing: loaded, incoming: incoming)
        XCTAssertTrue(again.additions.isEmpty && again.replacements.isEmpty)
    }

    func testTransferDetectsOfflineConflictsAndKnownAncestors() throws {
        let note = JournalEntry(day: "2025-10-10", text: "初稿")
        let first = try FolderMerge.combine(local: [note], remote: []).entries
        var one = first[0], two = first[0]
        one.modifiedAt.addTimeInterval(10)
        one.text = "本地改动"
        two.modifiedAt.addTimeInterval(20)
        two.text = "远端改动"
        let changes = try JournalTransfer(existing: first, incoming: [two])
        XCTAssertEqual(changes.replacements.map(\.text), ["远端改动"])
        let conflict = try JournalTransfer(existing: [one], incoming: [two])
        XCTAssertEqual(conflict.conflicts, 1)
        XCTAssertTrue(conflict.selected(includeUpdates: false).isEmpty)
        XCTAssertEqual(Set(conflict.selected(includeUpdates: true).map(\.text)), ["本地改动", "远端改动"])
    }

    func testNewOnlySelectionNeverImportsHalfAConflict() throws {
        let local = JournalEntry(day: "2026-03-01", text: "在电脑写")
        var remote = local
        remote.text = "在手机写"
        remote.modifiedAt.addTimeInterval(60)
        let extra = JournalEntry(day: local.day, text: "另一条")
        for (before, incoming) in [(local, remote), (remote, local)] {
            let review = try JournalTransfer(existing: [before], incoming: [incoming, extra])
            XCTAssertEqual(review.selected(includeUpdates: false).map(\.id), [extra.id])
            XCTAssertEqual(review.replacements.map(\.id), [local.id])
            let all = review.selected(includeUpdates: true)
            XCTAssertEqual(all.count, 3)
            XCTAssertEqual(Set(all.map(\.text)), [extra.text, local.text, remote.text])
            let again = try JournalTransfer(existing: all, incoming: [incoming, extra])
            XCTAssertTrue(again.selected(includeUpdates: true).isEmpty)
        }
    }
}
