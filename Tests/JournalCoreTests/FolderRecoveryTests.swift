import Foundation
import XCTest
@testable import JournalCore

final class FolderRecoveryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let replica = UUID()
    private var database: URL { root.appendingPathComponent("Database/journal-\(replica).sqlite") }
    private var journals: URL { root.appendingPathComponent("Journals/\(replica)") }
    private var backups: URL { root.appendingPathComponent("Backups/\(replica)") }
    private let manager = FileManager.default

    override func setUpWithError() throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try manager.removeItem(at: root) }

    private func exchange(_ entries: [JournalEntry]) throws -> [JournalEntry] {
        try FolderSync.exchange(entries, in: root, replica: replica).entries
    }

    private func recoveryPoints() throws -> [URL] {
        try manager.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".sqlite.bak") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func testEmptyConnectionCreatesDirectoriesWithoutMovingUserDocuments() throws {
        let external = root.appendingPathComponent("Database/work.sqlite")
        try manager.createDirectory(at: external.deletingLastPathComponent(), withIntermediateDirectories: false)
        let bytes = Data("other documents".utf8)
        try bytes.write(to: external)
        XCTAssertTrue(try exchange([]).isEmpty)
        XCTAssertEqual(try Data(contentsOf: external), bytes)
        XCTAssertEqual(try Set(manager.contentsOfDirectory(atPath: root.path)), ["Database", "Backups", "Journals"])
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: journals.path).isEmpty)
        XCTAssertTrue(try recoveryPoints().isEmpty)
    }

    func testExistingLegacySubfolderMigratesWithoutRewritingEarlierSnapshots() throws {
        let legacy = root.appendingPathComponent("BananaJournal Sync")
        try manager.createDirectory(at: legacy, withIntermediateDirectories: false)
        let oldOwn = legacy.appendingPathComponent("journal-\(replica).sqlite")
        let oldPhone = legacy.appendingPathComponent("journal-\(UUID()).json")
        let macBytes = try JournalDatabase.encode([JournalEntry(day: "2026-01-01", text: "旧电脑")])
        let phoneBytes = try JournalDisk.encode([JournalEntry(day: "2026-01-02", text: "旧手机")])
        try macBytes.write(to: oldOwn)
        try phoneBytes.write(to: oldPhone)
        var loaded = try exchange([])
        XCTAssertEqual(Set(loaded.map(\.text)), ["旧电脑", "旧手机"])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database)), loaded)
        XCTAssertTrue(try recoveryPoints().isEmpty)
        loaded[0].text = "新手机"
        loaded[0].modifiedAt.addTimeInterval(1)
        let updated = try exchange(loaded)
        XCTAssertEqual(try exchange(updated), updated)
        XCTAssertEqual(try Data(contentsOf: oldOwn), macBytes)
        XCTAssertEqual(try Data(contentsOf: oldPhone), phoneBytes)
        XCTAssertEqual(try recoveryPoints().count, 1)
    }

    func testOnlyThreePreviousDatabasesAndNoDuplicatesForUnchangedRecords() throws {
        var entries = try exchange([JournalEntry(day: "2026-01-01", text: "记录0")])
        XCTAssertTrue(try recoveryPoints().isEmpty)
        for n in 1...5 {
            entries[0].text = "记录\(n)"
            entries[0].modifiedAt.addTimeInterval(1)
            entries = try exchange(entries)
            let before = try recoveryPoints()
            XCTAssertEqual(before.count, min(3, n))
            XCTAssertEqual(try exchange(entries), entries)
            XCTAssertEqual(try recoveryPoints(), before)
        }
        let texts = try recoveryPoints().map { try JournalDatabase.decode(Data(contentsOf: $0)).first?.text }
        XCTAssertEqual(texts, ["记录2", "记录3", "记录4"])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database)), entries)
    }

    func testRotationAcrossTheLastHalfMillisecondOfASecond() throws {
        try manager.createDirectory(at: backups, withIntermediateDirectories: true)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for (index, offset) in [0.9998, 1.001, 1.002, 1.003].enumerated() {
            let row = JournalEntry(day: "2026-01-01", text: "revision \(index)")
            try FolderSync.archive(JournalDatabase.encode([row]), in: backups, now: base.addingTimeInterval(offset))
        }
        let texts = try recoveryPoints().map { try JournalDatabase.decode(Data(contentsOf: $0)).first?.text }
        XCTAssertEqual(texts, ["revision 1", "revision 2", "revision 3"])
    }

    func testModifiedRecoveryPointIsNeitherMergedNorRemovedByRotation() throws {
        var entries = try exchange([JournalEntry(day: "2026-01-01", text: "开始")])
        entries[0].text = "第一次修改"
        entries = try exchange(entries)
        let file = try XCTUnwrap(recoveryPoints().first)
        let privateBytes = try JournalDatabase.encode([JournalEntry(day: "2026-02-01", text: "其他项目")])
        try privateBytes.write(to: file)
        for n in 1...5 {
            entries[0].text = "记录\(n)"
            entries = try exchange(entries)
            XCTAssertEqual(entries.count, 1)
        }
        XCTAssertEqual(try Data(contentsOf: file), privateBytes)
    }

    func testFailedPublicationRestoresAllAffectedPages() throws {
        let initial = try exchange([JournalEntry(day: "2026-02-01", text: "旧日记")])
        var next = initial
        next[0].deletedAt = Date()
        next.append(JournalEntry(day: "2026-03-01", text: "新日记"))
        XCTAssertThrowsError(try FolderSync.backupPages(next, previous: initial, in: journals) {
            throw FolderSyncError.changed
        })
        let original = journals.appendingPathComponent("2026-02-01.md")
        XCTAssertEqual(try Data(contentsOf: original), JournalMarkdownCodec.encode(initial))
        XCTAssertFalse(manager.fileExists(atPath: journals.appendingPathComponent("2026-03-01.md").path))
    }

    func testRecoverPreviousVersionAsIndependentCopyWithoutOverwritingCurrentVersion() throws {
        let original = JournalEntry(day: "2026-02-03", text: "旧版本", mood: "🍌", isStarred: true,
                                    sourceID: "import", sourceHash: "source")
        var latest = try exchange([original])
        latest[0].text = "最新版本"
        latest[0].modifiedAt.addTimeInterval(120)
        latest = try exchange(latest)
        let file = try XCTUnwrap(recoveryPoints().first)
        XCTAssertTrue(file.lastPathComponent.hasSuffix(".sqlite.bak"))
        let snapshot = try JournalDatabase.decode(Data(contentsOf: file))
        let copies = try JournalTransfer.recover(snapshot, existing: latest)
        let copy = try XCTUnwrap(copies.first)
        XCTAssertEqual(copies.count, 1)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.text, original.text)
        XCTAssertEqual(copy.day, original.day)
        XCTAssertEqual(copy.mood, original.mood)
        XCTAssertTrue(copy.isStarred)
        XCTAssertNil(copy.sourceID)
        XCTAssertNil(copy.sourceHash)
        XCTAssertNil(copy.syncHistory)
        let merged = try exchange(latest + copies)
        XCTAssertEqual(merged.first { $0.id == original.id }, latest.first)
        XCTAssertEqual(Set(merged.map(\.text)), ["旧版本", "最新版本"])
        XCTAssertTrue(try JournalTransfer.recover(snapshot, existing: merged).isEmpty)
    }

    func testRecoverySkipsUnchangedAndArchivedRowsAndPreservesTombstones() throws {
        var trashed = JournalEntry(day: "2026-01-01", text: "移入回收站前")
        let unchanged = JournalEntry(day: "2026-01-02", text: "没改过")
        let oldTrash = JournalEntry(day: "2025-12-31", text: "旧回收站", deletedAt: Date())
        let backup = [trashed, unchanged, oldTrash]
        trashed.deletedAt = Date()
        trashed.modifiedAt.addTimeInterval(60)
        var newer = unchanged
        newer.modifiedAt.addTimeInterval(120)
        newer.isStarred = true
        newer.syncHistory = ["latest"]
        let existing = [trashed, newer]
        let recovered = try JournalTransfer.recover(backup, existing: existing)
        XCTAssertEqual(recovered.map(\.text), ["移入回收站前"])
        XCTAssertNil(recovered[0].deletedAt)
        XCTAssertNotEqual(recovered[0].id, trashed.id)
        XCTAssertTrue(try JournalTransfer.recover(backup, existing: existing + recovered).isEmpty)
        var edited = recovered[0]
        edited.text = "恢复后继续写"
        XCTAssertTrue(try JournalTransfer.recover(backup, existing: existing + [edited]).isEmpty)
        edited.deletedAt = Date()
        let again = try JournalTransfer.recover(backup, existing: existing + [edited])
        XCTAssertEqual(again.count, 1)
        XCTAssertNotEqual(again[0].id, edited.id)
        XCTAssertThrowsError(try JournalTransfer.recover([unchanged, unchanged], existing: existing))
    }

    func testFreshDeviceRestorationSurvivesLaterArrivalOfRemoteDeletion() throws {
        let active = try exchange([JournalEntry(day: "2026-02-01", text: "可恢复")])
        var deleted = active
        deleted[0].deletedAt = Date()
        deleted[0].modifiedAt.addTimeInterval(60)
        _ = try exchange(deleted)
        let restored = try JournalTransfer.recover(active, existing: [])
        XCTAssertEqual(restored, try JournalTransfer.recover(active, existing: []))
        let merged = try FolderSync.exchange(restored, in: root, replica: UUID())
        XCTAssertEqual(merged.entries.filter { $0.deletedAt == nil }.map(\.text), ["可恢复"])
        XCTAssertNotNil(merged.entries.first { $0.id == active[0].id }?.deletedAt)
    }
}
