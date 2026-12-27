import Foundation
import XCTest
@testable import JournalCore

final class FolderSyncTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let mac = UUID()
    private let phone = UUID()
    private var sync: URL { folder.appendingPathComponent("Database") }
    private var macFile: URL { sync.appendingPathComponent("journal-\(mac.uuidString).sqlite") }
    private var legacyMacFile: URL { sync.appendingPathComponent("journal-\(mac.uuidString).json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func entry(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-02-12", text: text, mood: "🍌", isStarred: true)
    }

    private func exchange(_ entries: [JournalEntry], from id: UUID) throws -> FolderSyncResult {
        try FolderSync.exchange(entries, in: folder, replica: id)
    }

    func testRoundTripAndNoWritesForUnchangedEntries() throws {
        let first = try exchange([entry("今天在想🍃\n#生活")], from: mac)
        XCTAssertEqual(first.uploaded, 1)
        XCTAssertEqual(first.downloaded, 0)
        let snapshot = try Data(contentsOf: macFile)
        XCTAssertTrue(snapshot.starts(with: "SQLite format 3\0".utf8))
        XCTAssertEqual(try JournalDatabase.decode(snapshot), first.entries)
        let before = try macFile.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let second = try exchange([], from: phone)
        XCTAssertEqual(second.downloaded, 1)
        XCTAssertEqual(second.uploaded, 0)
        XCTAssertEqual(second.entries, first.entries)
        let repeatSync = try exchange(try JournalDatabase.decode(JournalDatabase.encode(second.entries)), from: mac)
        XCTAssertEqual(repeatSync.downloaded, 0)
        XCTAssertEqual(repeatSync.uploaded, 0)
        XCTAssertEqual(repeatSync.conflicts, 0)
        let after = try macFile.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        XCTAssertTrue(try XCTUnwrap(before).isEqual(after))
        let names = try FileManager.default.contentsOfDirectory(atPath: sync.path)
        XCTAssertEqual(Set(names), Set([mac, phone].map { "journal-\($0.uuidString).sqlite" }))
    }

    func testAlreadySyncedJSONMigratesOnceWithoutRewritingOrReplayingIt() throws {
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: false)
        let original = try FolderMerge.combine(local: [entry("旧日记")], remote: []).entries
        let legacy = try JournalDisk.encode(original)
        XCTAssertEqual(legacy.first, UInt8(ascii: "{"))
        try legacy.write(to: legacyMacFile)
        let migrated = try exchange(original, from: mac)
        XCTAssertEqual(migrated.uploaded + migrated.downloaded + migrated.conflicts, 0)
        XCTAssertEqual(migrated.entries, original)
        let database = try Data(contentsOf: macFile)
        XCTAssertTrue(database.starts(with: "SQLite format 3\0".utf8))
        XCTAssertEqual(try JournalDatabase.decode(database), original)
        let before = try macFile.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        _ = try exchange(migrated.entries, from: mac)
        let after = try macFile.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        XCTAssertTrue(try XCTUnwrap(before).isEqual(after))

        var changed = try XCTUnwrap(migrated.entries.first)
        changed.text = "本机修改"
        changed.modifiedAt.addTimeInterval(60)
        let fresh = try exchange([changed], from: mac)
        let other = try exchange([], from: phone)
        XCTAssertEqual(other.entries, fresh.entries)
        XCTAssertEqual(other.entries.map(\.text), ["本机修改"])
        XCTAssertEqual(other.conflicts, 0)
        XCTAssertEqual(try Data(contentsOf: legacyMacFile), legacy)
    }

    func testMixedLegacyAndSQLitePeersAreMergedIntoCompletePrivateSnapshot() throws {
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: false)
        let old = try JournalDisk.encode([entry("旧手机")])
        let legacyPhone = sync.appendingPathComponent("journal-\(phone.uuidString).json")
        try old.write(to: legacyPhone)
        let tablet = sync.appendingPathComponent("journal-\(UUID().uuidString).sqlite")
        let peer = try JournalDatabase.encode([entry("平板")])
        try peer.write(to: tablet)
        let unrelated = sync.appendingPathComponent("journal-not-a-device.sqlite")
        let privateBytes = Data("personal".utf8)
        try privateBytes.write(to: unrelated)
        let result = try exchange([entry("电脑")], from: mac)
        let saved = try JournalDatabase.decode(Data(contentsOf: macFile))
        XCTAssertEqual(saved, result.entries)
        XCTAssertEqual(Set(saved.map(\.text)), ["旧手机", "平板", "电脑"])
        XCTAssertEqual(try Data(contentsOf: legacyPhone), old)
        XCTAssertEqual(try Data(contentsOf: tablet), peer)
        XCTAssertEqual(try Data(contentsOf: unrelated), privateBytes)
    }

    func testCorruptLegacyJSONStopsMigrationBeforeWritingSQLite() throws {
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: false)
        let broken = Data("{".utf8)
        try broken.write(to: legacyMacFile)
        XCTAssertThrowsError(try exchange([entry("草稿")], from: mac))
        XCTAssertFalse(FileManager.default.fileExists(atPath: macFile.path))
        XCTAssertEqual(try Data(contentsOf: legacyMacFile), broken)
    }

    func testIndependentEntriesAndClockSkew() throws {
        let a = try exchange([entry("电脑")], from: mac)
        let b = try exchange([entry("手机")], from: phone)
        XCTAssertEqual(b.entries.count, 2)
        XCTAssertEqual(b.downloaded, 1)
        XCTAssertEqual(b.uploaded, 1)
        var edited = try XCTUnwrap(a.entries.first)
        edited.text = "电脑又写了一段"
        edited.modifiedAt = edited.modifiedAt.addingTimeInterval(-600)
        let c = try exchange([edited], from: mac)
        XCTAssertEqual(c.conflicts, 0)
        let d = try exchange(b.entries, from: phone)
        XCTAssertEqual(Set(d.entries.map(\.text)), ["电脑又写了一段", "手机"])
        XCTAssertEqual(c.entries, d.entries)
        XCTAssertEqual(d.uploaded, 0)
    }

    func testConcurrentEditsKeepBothAndConverge() throws {
        let first = try exchange([entry("泡茶")], from: mac)
        var left = try XCTUnwrap(first.entries.first)
        var right = left
        left.text = "泡红茶"
        right.text = "泡绿茶"
        // Equal times must have the same deterministic result in either direction.
        let a = try FolderMerge.combine(local: [left], remote: [right])
        let b = try FolderMerge.combine(local: [right], remote: [left])
        XCTAssertEqual(a.entries, b.entries)
        XCTAssertEqual(a.conflicts, 1)
        let laptop = try exchange([left], from: mac)
        let mobile = try exchange([right], from: phone)
        XCTAssertEqual(mobile.entries, a.entries)
        XCTAssertEqual(Set(mobile.entries.map(\.text)), ["泡红茶", "泡绿茶"])
        let again = try exchange(laptop.entries, from: mac)
        XCTAssertEqual(again.entries, mobile.entries)
        XCTAssertEqual(again.conflicts, 0)
        XCTAssertEqual(again.uploaded, 0)
    }

    func testOfflineDevicesIndependentlyResolveTheSameConflict() throws {
        let initial = try exchange([entry("出发")], from: mac)
        let otherFolder = folder.appendingPathComponent("phone")
        let otherSync = otherFolder.appendingPathComponent(sync.lastPathComponent)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: sync, to: otherSync)

        var left = try XCTUnwrap(initial.entries.first)
        var right = left
        left.text = "火车"
        right.text = "轮船"
        let desktop = try exchange([left], from: mac)
        let mobile = try FolderSync.exchange([right], in: otherFolder, replica: phone)
        XCTAssertEqual(desktop.conflicts + mobile.conflicts, 0)

        // Simulate a provider delivering both offline writes before either app opens.
        let phoneFile = otherSync.appendingPathComponent("journal-\(phone.uuidString).sqlite")
        try Data(contentsOf: macFile).write(to: otherSync.appendingPathComponent(macFile.lastPathComponent))
        try FileManager.default.copyItem(at: phoneFile, to: sync.appendingPathComponent(phoneFile.lastPathComponent))
        let desktopMerge = try exchange(desktop.entries, from: mac)
        let mobileMerge = try FolderSync.exchange(mobile.entries, in: otherFolder, replica: phone)
        XCTAssertEqual(desktopMerge.conflicts, 1)
        XCTAssertEqual(desktopMerge.entries, mobileMerge.entries)
        XCTAssertEqual(Set(desktopMerge.entries.map(\.text)), ["火车", "轮船"])
        try Data(contentsOf: phoneFile).write(to: sync.appendingPathComponent(phoneFile.lastPathComponent))
        let converged = try exchange(desktopMerge.entries, from: mac)
        XCTAssertEqual(converged.entries, mobileMerge.entries)
        XCTAssertEqual(converged.uploaded + converged.downloaded + converged.conflicts, 0)
    }

    func testDeletionWinsOverStaleDeviceAndRestoreIsCausal() throws {
        let initial = try exchange([entry("过期的提醒")], from: mac)
        var removed = try XCTUnwrap(initial.entries.first)
        removed.modifiedAt.addTimeInterval(60)
        removed.deletedAt = removed.modifiedAt
        let deleted = try exchange([removed], from: phone)
        let stale = try exchange(initial.entries, from: mac)
        XCTAssertEqual(stale.entries, deleted.entries)
        XCTAssertNotNil(stale.entries.first?.deletedAt)
        var restored = try XCTUnwrap(stale.entries.first)
        restored.modifiedAt.addTimeInterval(30)
        restored.deletedAt = nil
        let result = try exchange([restored], from: mac)
        let final = try exchange(deleted.entries, from: phone)
        XCTAssertEqual(result.entries, final.entries)
        XCTAssertNil(final.entries.first?.deletedAt)
        XCTAssertEqual(final.entries.count, 1)
    }

    func testDeletionConcurrentWithEditPreservesEditedText() throws {
        let initial = try exchange([entry("原文")], from: mac)
        var removed = try XCTUnwrap(initial.entries.first)
        var edited = removed
        removed.deletedAt = Date()
        edited.text = "新内容"
        _ = try exchange([removed], from: mac)
        let other = try exchange([edited], from: phone)
        XCTAssertEqual(other.conflicts, 1)
        XCTAssertEqual(other.entries.first { $0.deletedAt == nil }?.text, "新内容")
        XCTAssertEqual(other.entries.first { $0.deletedAt != nil }?.id, removed.id)
    }

    func testIdenticalIndependentImportsDoNotDuplicate() throws {
        var source = entry("午饭")
        source.sourceID = "logseq:sample"
        _ = try exchange([source], from: mac)
        source.modifiedAt.addTimeInterval(60)
        source.createdAt.addTimeInterval(60)
        let result = try exchange([source], from: phone)
        XCTAssertEqual(result.entries.count, 1)
        XCTAssertEqual(result.conflicts, 0)
    }

    func testFirstUploadInFlightReplaysLocalEditAndNewEntry() throws {
        let original = entry("同步开始")
        let transfer = try exchange([original], from: mac)
        var changed = original
        changed.text = "在等待时继续写"
        let current = [changed, entry("新日记")]
        let replayed = try FolderSync.reconcile(transfer, base: [original], current: current)
        XCTAssertEqual(replayed.uploaded, transfer.uploaded)
        XCTAssertEqual(replayed.conflicts, 0)
        XCTAssertEqual(Set(replayed.entries.map(\.text)), Set(current.map(\.text)))
        let next = try exchange(replayed.entries, from: mac)
        XCTAssertEqual(next.uploaded, 2)
        XCTAssertEqual(next.conflicts, 0)
        XCTAssertEqual(try exchange([], from: phone).entries, next.entries)
    }

    func testInFlightConflictPreservesConcurrentEditsAndIndependentDownloads() throws {
        let base = try exchange([entry("出门")], from: mac).entries
        var mobile = try XCTUnwrap(base.first)
        var laptop = mobile
        mobile.text = "去公园"
        laptop.text = "去看展"
        _ = try exchange([mobile, entry("独立的记录")], from: phone)
        let transfer = try exchange(base, from: mac)
        XCTAssertEqual(try FolderSync.reconcile(transfer, base: base, current: base).entries, transfer.entries)
        let replayed = try FolderSync.reconcile(transfer, base: base, current: [laptop])
        XCTAssertEqual(replayed.conflicts, 1)
        XCTAssertEqual(Set(replayed.entries.map(\.text)), ["去公园", "去看展", "独立的记录"])
        let next = try exchange(replayed.entries, from: mac)
        XCTAssertEqual(next.conflicts, 0)
        XCTAssertEqual(next.entries, replayed.entries)
    }

    func testCorruptSnapshotPreventsOverwriteAndUnrelatedFilesAreUntouched() throws {
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: false)
        let unrelated = sync.appendingPathComponent("notes.json")
        let bytes = Data("personal".utf8)
        try bytes.write(to: unrelated)
        _ = try exchange([entry("写作")], from: mac)
        XCTAssertEqual(try Data(contentsOf: unrelated), bytes)
        try bytes.write(to: macFile)
        XCTAssertThrowsError(try exchange([entry("新日记")], from: mac))
        XCTAssertEqual(try Data(contentsOf: macFile), bytes)
        XCTAssertThrowsError(try exchange([entry("新日记")], from: phone))
    }

    func testRejectsSymlinkedDirectoryAndEntries() throws {
        let outside = folder.appendingPathComponent("do-not-touch")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: sync, withDestinationURL: outside)
        XCTAssertThrowsError(try exchange([entry("x")], from: mac))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        try FileManager.default.removeItem(at: sync)
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: false)
        let victim = outside.appendingPathComponent("journal.json")
        let data = try JournalDisk.encode([entry("外部文件")])
        try data.write(to: victim)
        try FileManager.default.createSymbolicLink(at: macFile, withDestinationURL: victim)
        XCTAssertThrowsError(try exchange([entry("y")], from: phone))
        XCTAssertThrowsError(try exchange([entry("z")], from: mac))
        try FileManager.default.removeItem(at: macFile)
        try FileManager.default.linkItem(at: victim, to: macFile)
        XCTAssertThrowsError(try exchange([entry("w")], from: phone))
        XCTAssertEqual(try Data(contentsOf: victim), data)
    }

    func testOwnSnapshotWithLowercaseReplicaIDUpdatesInPlace() throws {
        let id = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))
        let file = sync.appendingPathComponent("journal-\(id.uuidString).sqlite")
        let lower = sync.appendingPathComponent("journal-\(id.uuidString.lowercased()).sqlite")
        var entries = try exchange([entry("最初")], from: id).entries
        try FileManager.default.moveItem(at: file, to: lower)
        entries[0].text = "修改后"
        let updated = try exchange(entries, from: id)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: lower)), updated.entries)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sync.path).count, 1)
    }
}
