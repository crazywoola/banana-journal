import Foundation
import XCTest
@testable import JournalCore

final class JournalMarkdownStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var disk: JournalDisk!
    private var metadata: URL { root.appendingPathComponent("JournalIndex.json") }
    private var oldFile: URL { root.appendingPathComponent("Journal.json") }
    private var undo: URL { root.appendingPathComponent("JournalUndo.json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        disk = JournalDisk(directory: root)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func page(_ day: String) -> URL { disk.markdownDirectory.appendingPathComponent(day + ".md") }

    func testBackgroundProgressFollowsChangedDatesAndFinalIndexCommit() async throws {
        let first = JournalEntry(day: "2025-01-01", text: "早安")
        let sameDay = JournalEntry(day: first.day, text: "晚安")
        let last = JournalEntry(day: "2025-01-02", text: "出发")
        let target = try XCTUnwrap(disk)
        let firstURL = page(first.day), lastURL = page(last.day), index = metadata
        let samples = JournalProgressSamples()
        try await Task.detached {
            try target.save([last, first, sameDay]) { done, total in
                samples.record(done, total)
                if done == 1 {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))
                    XCTAssertFalse(FileManager.default.fileExists(atPath: lastURL.path))
                }
                if done == total {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: lastURL.path))
                    XCTAssertTrue(FileManager.default.fileExists(atPath: index.path))
                }
            }
        }.value
        XCTAssertEqual(samples.values, [[0, 2], [1, 2], [2, 2]])
        let metadataOnly = JournalProgressSamples()
        var starred = last
        starred.isStarred = true
        try target.save([starred, first, sameDay]) { metadataOnly.record($0, $1) }
        XCTAssertEqual(metadataOnly.values, [[0, 0]])
    }

    func testRejectedExternalChangeNeverReportsSuccessfulCompletion() throws {
        var item = JournalEntry(day: "2025-10-01", text: "原始内容")
        try disk.save([item])
        try Data("外部修改".utf8).write(to: page(item.day))
        item.text = "未保存"
        let samples = JournalProgressSamples()
        XCTAssertThrowsError(try disk.save([item]) { samples.record($0, $1) })
        XCTAssertEqual(samples.values, [[0, 1]])
    }

    func testTextHashTracksByteChangesAcrossMetadataOnlySaveAndDayMove() throws {
        var item = JournalEntry(day: "2026-01-01", text: "café")
        try disk.save([item])
        item.isStarred = true
        try disk.save([item])
        item.text = "cafe\u{301}"
        item.modifiedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try disk.save([item])
        let restored = try XCTUnwrap(JournalDisk(directory: root).load().first)
        XCTAssertEqual(restored.modifiedAt, item.modifiedAt)
        XCTAssertEqual(Data(restored.text.utf8), Data(item.text.utf8))
        item.day = "2025-12-31"
        try disk.save([item])
        XCTAssertEqual(try JournalDisk(directory: root).load(), [item])
    }

    func testMarkdownIsPrimaryAndPrivateMetadataStaysPrivate() throws {
        var a = JournalEntry(day: "2025-01-03", text: "# 计划\n- [ ] **出发**", mood: "🍌",
                             isStarred: true, sourceID: "private-source", sourceHash: "origin")
        a.syncHistory = ["history-marker"]
        let b = JournalEntry(day: a.day, text: "未公开的删除记录", deletedAt: Date())
        let c = JournalEntry(day: a.day, text: "第二条\n\n")
        try disk.save([a, b, c])
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        let md = try String(contentsOf: page(a.day), encoding: .utf8)
        XCTAssertTrue(md.contains(a.text))
        XCTAssertTrue(md.contains(c.text))
        for marker in [b.text, "history-marker", "private-source"] { XCTAssertFalse(md.contains(marker)) }
        XCTAssertFalse(try String(contentsOf: metadata, encoding: .utf8).contains("出发"))
        XCTAssertEqual(try JournalDisk(directory: root).load(), [a, b, c])
        var removed = a
        removed.deletedAt = Date()
        var removedC = c
        removedC.deletedAt = Date()
        try disk.save([removed, b, removedC])
        XCTAssertFalse(FileManager.default.fileExists(atPath: page(a.day).path))
        XCTAssertEqual(try disk.load(), [removed, b, removedC])
        try disk.save([a, b, removedC])
        XCTAssertEqual(try disk.load(), [a, b, removedC])
    }

    func testLegacyMigrationOnlyOnceAndKeepsBackup() throws {
        var a = JournalEntry(day: "2024-02-29", text: "从旧版迁移", mood: "🙂", isStarred: true)
        a.syncHistory = ["known"]
        let b = JournalEntry(day: "2023-05-06", text: "旧回收站", deletedAt: Date())
        let original = try JournalDisk.encode([a, b])
        try original.write(to: oldFile)
        XCTAssertEqual(try disk.load(), [a, b])
        XCTAssertTrue(try String(contentsOf: page(a.day), encoding: .utf8).contains(a.text))
        XCTAssertFalse(FileManager.default.fileExists(atPath: page(b.day).path))
        a.text = "迁移后编辑"
        try disk.save([a, b])
        XCTAssertEqual(try JournalDisk(directory: root).load(), [a, b])
        XCTAssertEqual(try Data(contentsOf: oldFile), original)
    }

    func testCustomFolderAndUnmarkedDateReadWithoutFormattingChanges() throws {
        let visible = root.appendingPathComponent("Documents")
        disk = JournalDisk(directory: root, markdownDirectory: visible)
        try FileManager.default.createDirectory(at: visible, withIntermediateDirectories: false)
        let data = Data("# 自己写的 Markdown\n\n正文 🌱\n".utf8)
        try data.write(to: page("2024-08-09"))
        try Data("ignore".utf8).write(to: page("notes"))
        let values = try disk.load()
        XCTAssertEqual(values.map(\.text), [String(decoding: data, as: UTF8.self)])
        XCTAssertEqual(try JournalDisk(directory: root, markdownDirectory: visible).load(), values)
        XCTAssertEqual(try Data(contentsOf: page("2024-08-09")), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: visible.appendingPathComponent("JournalIndex.json").path))
    }

    func testExternalEditSurvivesReloadAndBlocksStaleSaveAcrossDays() throws {
        let first = JournalEntry(day: "2023-01-01", text: "周日")
        var second = JournalEntry(day: "2023-01-02", text: "工作", mood: "🙂", isStarred: true)
        second.syncHistory = ["known"]
        try disk.save([first, second])
        let previous = try Data(contentsOf: page(first.day))
        let external = try String(contentsOf: page(second.day), encoding: .utf8)
            .replacingOccurrences(of: "工作", with: "外部更改")
        try Data(external.utf8).write(to: page(second.day), options: .atomic)
        var stale = [first, second]
        stale[0].text = "另一天的改动"
        stale[1].text = "尚未重载"
        XCTAssertThrowsError(try disk.save(stale))
        XCTAssertThrowsError(try JournalDisk(directory: root).save(stale))
        XCTAssertEqual(try Data(contentsOf: page(first.day)), previous)
        XCTAssertEqual(try String(contentsOf: page(second.day), encoding: .utf8), external)
        let changed = try disk.load()
        XCTAssertEqual(changed[1].text, "外部更改")
        XCTAssertEqual(changed[1].id, second.id)
        XCTAssertEqual(changed[1].syncHistory, second.syncHistory)
        XCTAssertTrue(changed[1].isStarred)
        XCTAssertEqual(try JournalDisk(directory: root).load(), changed)
    }

    func testMetadataOnlyChangeAndOtherDatesDoNotRewriteFiles() throws {
        var a = JournalEntry(day: "2026-04-01", text: "甲")
        var b = JournalEntry(day: "2026-04-02", text: "乙")
        try disk.save([a, b])
        let identifier = try XCTUnwrap(page(a.day).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier)
        a.isStarred = true
        b.text = "修改乙"
        try disk.save([a, b])
        XCTAssertTrue(identifier.isEqual(try page(a.day).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier))
        XCTAssertEqual(try disk.load(), [a, b])
    }

    func testMissingMarkerOrPageDoesNotEraseMetadata() throws {
        let items = ["甲", "乙"].map { JournalEntry(day: "2024-02-29", text: $0) }
        try disk.save(items)
        let original = try Data(contentsOf: metadata)
        let url = page(items[0].day)
        try Data("合并后的无标记文本".utf8).write(to: url)
        XCTAssertThrowsError(try disk.load())
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try disk.load())
        XCTAssertEqual(try Data(contentsOf: metadata), original)
    }

    func testRejectsLinkedPagesAndPrivateFiles() throws {
        let target = root.appendingPathComponent("outside")
        let contents = Data("do not touch".utf8)
        try contents.write(to: target)
        _ = try disk.load()
        let a = JournalEntry(day: "2026-01-30", text: "笔记")
        let url = page(a.day)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        XCTAssertThrowsError(try disk.load())
        XCTAssertThrowsError(try disk.save([a]))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.linkItem(at: target, to: url)
        XCTAssertThrowsError(try disk.load())
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: target)
        XCTAssertThrowsError(try disk.save([a]))
        XCTAssertEqual(try Data(contentsOf: target), contents)
    }

    func testAnotherSessionCannotOverwriteNewerIndexOrLoseEntries() throws {
        var a = JournalEntry(day: "2024-05-06", text: "原文")
        try disk.save([a])
        let other = JournalDisk(directory: root)
        let stale = try other.load()
        a.isStarred = true
        try disk.save([a])
        XCTAssertThrowsError(try other.save(stale))
        XCTAssertThrowsError(try disk.save([]))
        XCTAssertEqual(try disk.load(), [a])
    }

    func testInterruptedWriteRollsBackBeforeCommitAndRetainsCommittedFilesAfterwards() throws {
        let entry = JournalEntry(day: "2024-06-02", text: "写入之前")
        try disk.save([entry])
        let url = page(entry.day)
        let before = try Data(contentsOf: url)
        let after = Data("写入中断".utf8)
        let hash = JournalMarkdownFiles.digest(try Data(contentsOf: metadata))
        let pages = [["day": entry.day, "before": before.base64EncodedString(),
                      "afterHash": JournalMarkdownFiles.digest(after)]]
        let interrupted: [String: Any] = ["oldIndex": hash, "newIndex": "pending", "pages": pages]
        try JSONSerialization.data(withJSONObject: interrupted).write(to: undo)
        try after.write(to: url)
        XCTAssertEqual(try JournalDisk(directory: root).load(), [entry])
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: undo.path))

        let committed: [String: Any] = ["oldIndex": "earlier", "newIndex": hash, "pages": pages]
        try JSONSerialization.data(withJSONObject: committed).write(to: undo)
        XCTAssertEqual(try JournalDisk(directory: root).load(), [entry])
        XCTAssertFalse(FileManager.default.fileExists(atPath: undo.path))
    }

    func testRejectsLinkedMarkdownDirectory() throws {
        let destination = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: disk.markdownDirectory, withDestinationURL: destination)
        XCTAssertThrowsError(try disk.load())
        XCTAssertThrowsError(try disk.save([JournalEntry(day: "2026-04-01", text: "保护")]))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    func testExternalIndexEditDuringBatchCommitIsNotOverwritten() throws {
        let rows = ["2025-01-01", "2025-01-02"].map { JournalEntry(day: $0, text: "记录") }
        try disk.save(rows)
        let url = metadata
        let external = Data("外部恢复中的索引".utf8)
        let changed = rows.map { item -> JournalEntry in
            var copy = item
            copy.text += "编辑"
            return copy
        }
        XCTAssertThrowsError(try disk.save(changed) { done, _ in
            if done == 1 { try? external.write(to: url, options: .atomic) }
        })
        XCTAssertEqual(try Data(contentsOf: url), external)
        XCTAssertTrue(FileManager.default.fileExists(atPath: undo.path))
    }
}
