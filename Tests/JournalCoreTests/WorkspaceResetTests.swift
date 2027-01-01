import Foundation
import XCTest
@testable import JournalCore

final class WorkspaceResetTests: XCTestCase {
    private let fm = FileManager.default
    private let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var root: URL { sandbox.appendingPathComponent("Support") }
    private var pages: URL { sandbox.appendingPathComponent("Documents/Journals") }
    private var disk: JournalDisk { JournalDisk(directory: root, markdownDirectory: pages) }
    private let entry = JournalEntry(day: "2024-02-29", text: "虚构日记")

    override func setUpWithError() throws {
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: sandbox)
    }

    private func write(_ name: String, in directory: URL, _ text: String = "test") throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }

    private func names(_ directory: URL) throws -> Set<String> {
        Set(try fm.contentsOfDirectory(atPath: directory.path))
    }

    private func stage(_ name: String, from directory: URL, committed: Bool = false) throws {
        let stage = root.appendingPathComponent(committed ? ".WorkspaceResetCommitted" : ".WorkspaceReset")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try fm.moveItem(at: directory.appendingPathComponent(name), to: stage.appendingPathComponent(name))
    }

    func testResetPreservesUnmanagedFilesAndInvalidatesSharedSession() throws {
        let db = disk
        let copy = db
        try db.save([entry, JournalEntry(day: entry.day, text: "回收站", deletedAt: Date())])
        var draft = JournalDraft()
        draft.text = "草稿"
        try db.saveDraft(draft)
        try db.preserveBrokenDraft()
        try db.saveDraft(draft)
        try JournalDisk.encode([entry]).write(to: root.appendingPathComponent("Journal.json"))
        for name in ["Journal.sqlite", "Journal.sqlite-wal", "Journal.sqlite-shm", "Journal.sqlite-journal",
                     "QuickDraft.json", "JournalUndo.json", "SavedCollections.json"] {
            try write(name, in: root)
        }
        try db.detachWorkspace()
        let extra = ["Notes.md", "2023-02-29.md", "2024-02-29.md.bak", "Journal.sqlite", "旅行.txt"]
        for name in extra { try write(name, in: pages) }
        try fm.createDirectory(at: pages.appendingPathComponent("archive"), withIntermediateDirectories: false)
        try write("2020-01-01.md", in: pages.appendingPathComponent("archive"))
        try write("Draft.json.damaged-notes", in: root)
        try write("2025-01-01.md", in: root)
        try copy.resetWorkspace()
        XCTAssertEqual(try names(root), ["Draft.json.damaged-notes", "2025-01-01.md", "WorkspaceDetached"])
        XCTAssertEqual(try names(pages), Set(extra + ["archive"]))
        XCTAssertEqual(try names(pages.appendingPathComponent("archive")), ["2020-01-01.md"])
        XCTAssertTrue(try disk.load().isEmpty)
        XCTAssertTrue(try db.loadDraft().text.isEmpty)
        let fresh = JournalEntry(day: entry.day, text: "重新开始")
        try db.save([fresh])
        XCTAssertEqual(try disk.load(), [fresh])
    }

    func testDamagedLibraryAndLegacyBackupCannotReappear() throws {
        let db = JournalDisk(directory: root)
        try db.resetWorkspace()
        try db.save([entry])
        try write("JournalIndex.json", in: root, "{")
        try write("JournalUndo.json", in: root, "corrupt")
        try write("Draft.json", in: root, "corrupt")
        try JournalDisk.encode([entry]).write(to: root.appendingPathComponent("Journal.json"))
        XCTAssertThrowsError(try db.load())
        try db.resetWorkspace()
        try db.resetWorkspace()
        XCTAssertTrue(try db.load().isEmpty)
        XCTAssertTrue(try db.loadDraft().text.isEmpty)
        XCTAssertEqual(try names(root), ["Journals"])
    }

    func testPreflightRejectsUnsafeFilesBeforeMovingAnyJournals() throws {
        try disk.save([entry])
        let outside = sandbox.appendingPathComponent("outside")
        try write("outside", in: sandbox, "private")
        let link = pages.appendingPathComponent("2024-05-01.md")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try disk.resetWorkspace())
        XCTAssertEqual(try names(root), ["JournalIndex.json"])
        XCTAssertTrue(try names(pages).contains(entry.day + ".md"))
        try fm.removeItem(at: link)
        try fm.linkItem(at: outside, to: root.appendingPathComponent("Draft.json"))
        XCTAssertThrowsError(try disk.resetWorkspace())
        XCTAssertEqual(try Data(contentsOf: outside), Data("private".utf8))
        XCTAssertEqual(try disk.load(), [entry])
    }

    func testAncestorLinksAndParentTraversalCannotRedirectReset() throws {
        try disk.save([entry])
        let linked = sandbox.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: linked, withDestinationURL: pages.deletingLastPathComponent())
        for bad in [linked.appendingPathComponent("Journals"), root.appendingPathComponent("../Documents/Journals")] {
            XCTAssertThrowsError(try JournalDisk(directory: root, markdownDirectory: bad).resetWorkspace())
        }
        XCTAssertEqual(try disk.load(), [entry])
    }

    func testInterruptedMoveRollsBackBeforeDraftOrMarkdownAccess() throws {
        try disk.save([entry])
        var draft = JournalDraft()
        draft.text = "未完成"
        try disk.saveDraft(draft)
        try stage("Draft.json", from: root)
        try stage("JournalIndex.json", from: root)
        try stage(entry.day + ".md", from: pages)
        XCTAssertEqual(try disk.loadDraft(), draft)
        XCTAssertEqual(try disk.load(), [entry])
        XCTAssertFalse(try names(root).contains(".WorkspaceReset"))
    }

    func testInterruptedCleanupNeverReplaysMigrationOrTouchesNewFiles() throws {
        try disk.save([entry])
        try JournalDisk.encode([entry]).write(to: root.appendingPathComponent("Journal.json"))
        try stage("Journal.json", from: root, committed: true)
        try stage("JournalIndex.json", from: root, committed: true)
        try stage(entry.day + ".md", from: pages, committed: true)
        try write(entry.day + ".md", in: pages, "新内容")
        XCTAssertEqual(try disk.load().map(\.text), ["新内容"])
        XCTAssertEqual(try names(root), ["JournalIndex.json"])
    }

    func testRecoveryCollisionLeavesBothCopiesAndCanBeRetried() throws {
        try disk.save([entry])
        let name = entry.day + ".md"
        try stage(name, from: pages)
        try write(name, in: pages, "新内容")
        XCTAssertThrowsError(try disk.resetWorkspace()) { error in
            XCTAssertEqual(error as? WorkspaceResetError, .recoveryPending)
        }
        XCTAssertEqual(try Data(contentsOf: pages.appendingPathComponent(name)), Data("新内容".utf8))
        try fm.moveItem(at: pages.appendingPathComponent(name), to: sandbox.appendingPathComponent("saved"))
        XCTAssertEqual(try disk.load(), [entry])
    }

    func testCleanupRejectsSubstitutedDirectoryOrUnmanagedFiles() throws {
        try disk.save([entry])
        let cleanup = root.appendingPathComponent(".WorkspaceResetCommitted")
        try fm.createSymbolicLink(at: cleanup, withDestinationURL: pages)
        XCTAssertThrowsError(try disk.resetWorkspace())
        XCTAssertTrue(try names(pages).contains(entry.day + ".md"))
        try fm.removeItem(at: cleanup)
        try fm.createDirectory(at: cleanup, withIntermediateDirectories: false)
        try write("user-file", in: cleanup)
        XCTAssertThrowsError(try disk.load()) { error in
            XCTAssertEqual(error as? WorkspaceResetError, .recoveryPending)
        }
        XCTAssertEqual(try names(cleanup), ["user-file"])
    }

    func testDetachMarkerIsPersistentIdempotentAndRejectsLinks() throws {
        XCTAssertFalse(disk.isDetached)
        try disk.detachWorkspace()
        try disk.detachWorkspace()
        try disk.resetWorkspace()
        XCTAssertTrue(disk.isDetached)
        try disk.allowWorkspaceConnection()
        try disk.allowWorkspaceConnection()
        XCTAssertFalse(disk.isDetached)
        let outside = sandbox.appendingPathComponent("outside")
        try write("outside", in: sandbox, "private")
        try fm.createSymbolicLink(at: root.appendingPathComponent("WorkspaceDetached"), withDestinationURL: outside)
        XCTAssertTrue(disk.isDetached)
        XCTAssertThrowsError(try disk.detachWorkspace())
        XCTAssertThrowsError(try disk.allowWorkspaceConnection())
        XCTAssertEqual(try Data(contentsOf: outside), Data("private".utf8))
    }
}
