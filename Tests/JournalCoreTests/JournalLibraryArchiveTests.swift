import Foundation
import XCTest
@testable import JournalCore

final class JournalLibraryArchiveTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let files = FileManager.default
    private var disk: JournalDisk!
    private let day = "2026-02-16"

    override func setUpWithError() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        disk = JournalDisk(directory: root)
        try files.createDirectory(at: disk.mediaDirectory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: root)
    }

    private func export(_ entries: [JournalEntry], progress: JournalProgress? = nil) throws -> JournalLibraryArchive {
        try JournalLibraryArchive.create(entries: entries, markdown: disk.markdownDirectory,
                                         media: disk.mediaDirectory, progress: progress)
    }

    private func item() throws -> JournalMedia {
        try XCTUnwrap(JournalMedia(filename: "\(UUID()).mp4"))
    }

    private let videoHeader = Data([0, 0, 0, 20]) + Data("ftypisom".utf8) + Data(repeating: 0, count: 8)

    #if os(macOS)
    private func extract(_ archive: JournalLibraryArchive) throws -> URL {
        let folder = root.appendingPathComponent("unpacked")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", archive.url.path, "-d", folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        return folder
    }

    func testStreamingExportReopensAndSyncsWithoutPublishingUnrelatedFiles() throws {
        let video = try item(), trashMedia = try item(), unrelated = try item()
        let header = videoHeader
        let bytes = header + Data(repeating: 0xab, count: 2_500_001)
        try bytes.write(to: video.url(in: disk.mediaDirectory))
        try header.write(to: trashMedia.url(in: disk.mediaDirectory))
        try FolderSync.markManagedMedia(video, in: disk.mediaDirectory)
        try FolderSync.markManagedMedia(trashMedia, in: disk.mediaDirectory)
        try Data("not published".utf8).write(to: unrelated.url(in: disk.mediaDirectory))
        let first = JournalEntry(day: day, text: "🌿\n#阅读", media: [video], isStarred: true)
        let removed = JournalEntry(day: "2026-02-14", text: "回收站", media: [trashMedia], deletedAt: Date())
        let entries = [first, removed]
        try disk.save(entries)
        var draft = JournalDraft()
        draft.text = "unpublished"
        try disk.saveDraft(draft)
        try Data("unrelated".utf8).write(to: disk.markdownDirectory.appendingPathComponent("untitled.md"))
        let progress = JournalProgressSamples()
        let archive = try export(entries) { progress.record($0, $1) }
        let values = progress.values
        XCTAssertEqual(values.first, [0, 100])
        XCTAssertEqual(values.last, [100, 100])
        XCTAssertTrue(zip(values, values.dropFirst()).allSatisfy { $0[0] <= $1[0] })
        XCTAssertTrue(values.contains { $0[0] > 55 && $0[0] < 99 })
        XCTAssertTrue(archive.warnings.isEmpty)
        let copy = try extract(archive)
        let originals = copy.appendingPathComponent("Journals")
        let media = copy.appendingPathComponent("Media")
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("Journal.json")), try JournalDisk.encode(entries))
        XCTAssertEqual(try JournalLibraryArchive.read(from: copy), entries)
        XCTAssertEqual(try Data(contentsOf: originals.appendingPathComponent(day + ".md")),
                       try Data(contentsOf: disk.markdownDirectory.appendingPathComponent(day + ".md")))
        XCTAssertFalse(files.fileExists(atPath: originals.appendingPathComponent(removed.day + ".md").path))
        XCTAssertFalse(files.fileExists(atPath: originals.appendingPathComponent("untitled.md").path))
        XCTAssertFalse(files.fileExists(atPath: copy.appendingPathComponent("Draft.json").path))
        XCTAssertFalse(files.fileExists(atPath: unrelated.url(in: media).path))
        XCTAssertEqual(try Data(contentsOf: video.url(in: media)), bytes)
        XCTAssertEqual(try Data(contentsOf: trashMedia.url(in: media)), header)
        let restored = root.appendingPathComponent("restored-media")
        let available: Set<JournalMedia> = [video, trashMedia]
        let repairs = JournalTransfer.missingMedia(existing: entries, available: available, in: restored)
        XCTAssertEqual(repairs, entries)
        try FolderSync.restoreMedia(for: repairs, from: copy, to: restored)
        XCTAssertEqual(try Data(contentsOf: video.url(in: restored)), bytes)
        XCTAssertTrue(JournalTransfer.missingMedia(existing: entries, available: available, in: restored).isEmpty)
        let sync = try FolderSync.exchange([], in: copy, replica: UUID(), mediaDirectory: restored)
        XCTAssertEqual(Set(sync.entries.map(\.id)), Set(entries.map(\.id)))
    }

    func testHistoryOnlyIncludesCurrentDeviceAndReportsUnavailableMedia() throws {
        let cloud = root.appendingPathComponent("cloud")
        let owner = UUID()
        let record = JournalEntry(day: day, text: "current")
        try disk.save([record])
        for replica in [owner, UUID()] {
            let folder = cloud.appendingPathComponent("Backups/\(replica)")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let old = JournalEntry(day: day, text: replica == owner ? "history" : "other", media: [try item()])
            try FolderSync.archive(JournalDatabase.encode([old]), in: folder)
        }
        let archive = try JournalLibraryArchive.build(entries: [record], markdown: disk.markdownDirectory,
                                                       media: disk.mediaDirectory, historyRoot: cloud,
                                                       owner: owner, progress: nil)
        XCTAssertTrue(archive.warnings.contains { $0.contains("原件") })
        let copy = try extract(archive)
        let backups = copy.appendingPathComponent("Backups")
        let names = try files.subpathsOfDirectory(atPath: backups.path).filter { $0.hasSuffix(".bak") }
        XCTAssertEqual(names.count, 1)
        let old = try JournalDatabase.readSnapshot(at: backups.appendingPathComponent(XCTUnwrap(names.first)))
        XCTAssertEqual(old.map(\.text), ["history"])
    }

    func testPreservesExternalMarkdownBytesAndCleansTemporaryArchive() throws {
        _ = try disk.load()
        let original = Data("这是一段外部写入的正文\r\n\r\n".utf8)
        try original.write(to: disk.markdownDirectory.appendingPathComponent(day + ".md"))
        let entries = try disk.load()
        var archive: JournalLibraryArchive? = try export(entries)
        let url = try XCTUnwrap(archive?.url)
        let copy = try extract(XCTUnwrap(archive))
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("Journals/\(day).md")), original)
        archive = nil
        XCTAssertFalse(files.fileExists(atPath: url.path))
        try files.removeItem(at: copy.appendingPathComponent("Database"))
        try files.createSymbolicLink(at: copy.appendingPathComponent("Database"), withDestinationURL: root)
        XCTAssertThrowsError(try JournalLibraryArchive.read(from: copy))
    }
    #endif

    func testRejectsExternalEditsNewDatesAndChangesWhilePacking() throws {
        let entries = [JournalEntry(day: day, text: "loaded")]
        try disk.save(entries)
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        let original = try Data(contentsOf: page)
        try Data("external change".utf8).write(to: page)
        XCTAssertThrowsError(try export(entries))
        try original.write(to: page)
        let newDay = disk.markdownDirectory.appendingPathComponent("2026-02-17.md")
        try Data("new day".utf8).write(to: newDay)
        XCTAssertThrowsError(try export(entries))
        try files.removeItem(at: newDay)
        XCTAssertThrowsError(try export(entries) { done, _ in
            if done == 55 { try? Data("edit after packing".utf8).write(to: page, options: .atomic) }
        })
        XCTAssertEqual(try Data(contentsOf: page), Data("edit after packing".utf8))
        let refreshed = try disk.load()
        XCTAssertNoThrow(try export(refreshed))
    }

    func testRejectsUnrecoverableRenamedAttachmentWithNonemptyBytes() throws {
        let video = try item()
        let entries = [JournalEntry(day: day, text: "media", media: [video])]
        try disk.save(entries)
        try Data("ordinary document renamed to MP4".utf8).write(to: video.url(in: disk.mediaDirectory))
        try FolderSync.markManagedMedia(video, in: disk.mediaDirectory)
        XCTAssertThrowsError(try export(entries)) { error in
            guard case FolderSyncError.invalidMedia = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testRefusesManagedOriginalReplacedWithAnotherValidVideo() throws {
        let video = try item()
        let path = video.url(in: disk.mediaDirectory)
        try videoHeader.write(to: path)
        try FolderSync.markManagedMedia(video, in: disk.mediaDirectory)
        let entries = [JournalEntry(day: day, text: "", media: [video])]
        try disk.save(entries)
        XCTAssertNoThrow(try export(entries))
        let replacement = videoHeader + Data("private replacement".utf8)
        try replacement.write(to: path, options: .atomic)
        XCTAssertThrowsError(try JournalTransfer.validateMedia(for: entries, in: disk.mediaDirectory))
        XCTAssertThrowsError(try export(entries)) { error in
            guard case FolderSyncError.unmanagedMedia = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertEqual(try Data(contentsOf: path), replacement)
    }

    func testFailedMergeRollsBackOnlyNewUnmodifiedUnreferencedOriginals() throws {
        let source = root.appendingPathComponent("archive")
        let cloud = source.appendingPathComponent("Media")
        try files.createDirectory(at: cloud, withIntermediateDirectories: true)
        let local = disk.mediaDirectory
        let orphan = try item(), existing = try item(), repaired = try item(), trash = try item()
        let draftItem = try item(), draftEdit = try item(), linked = try item(), changed = try item(), replaced = try item()
        let all = [orphan, existing, repaired, trash, draftItem, draftEdit, linked, changed, replaced]
        for file in all { try videoHeader.write(to: file.url(in: cloud)) }
        try videoHeader.write(to: existing.url(in: local))
        try FolderSync.markManagedMedia(existing, in: local)
        let current = [
            JournalEntry(day: day, text: "before", media: [repaired]),
            JournalEntry(day: day, text: "trash", media: [trash], deletedAt: Date())
        ]
        var draft = JournalDraft()
        draft.media = [draftItem]
        draft.edit = JournalEntry(day: day, text: "", media: [draftEdit])
        try disk.save(current)
        let incoming = [JournalEntry(day: day, text: "import", media: all)]
        let installed = try FolderSync.restoreMedia(for: incoming, from: source, to: local)
        XCTAssertNil(installed[existing])
        XCTAssertEqual(installed.count, all.count - 1)
        try JournalTransfer.validateMedia(for: incoming, in: local)
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        let external = Data("external link to [video](../Media/\(linked.filename))".utf8)
        try external.write(to: page, options: .atomic)
        try (videoHeader + Data([2])).write(to: changed.url(in: local), options: .atomic)
        try FolderSync.markManagedMedia(changed, in: local)
        try (videoHeader + Data([3])).write(to: replaced.url(in: local), options: .atomic)
        XCTAssertThrowsError(try disk.save(current + incoming))
        try JournalTransfer.rollbackMedia(installed, existing: current, draft: draft,
                                          markdown: disk.markdownDirectory, in: local)
        XCTAssertEqual(try Data(contentsOf: page), external)
        XCTAssertFalse(files.fileExists(atPath: orphan.url(in: local).path))
        for file in all where file != orphan {
            XCTAssertTrue(files.fileExists(atPath: file.url(in: local).path))
        }
        for file in all { XCTAssertEqual(try Data(contentsOf: file.url(in: cloud)), videoHeader) }
    }

    func testMissingOrLinkedRequiredMediaFailsTheWholeExport() throws {
        let video = try item()
        let entries = [JournalEntry(day: day, text: "", media: [video], deletedAt: Date())]
        try disk.save(entries)
        XCTAssertThrowsError(try export(entries))
        let secret = root.appendingPathComponent("private")
        try Data([1]).write(to: secret)
        try files.createSymbolicLink(at: video.url(in: disk.mediaDirectory), withDestinationURL: secret)
        XCTAssertThrowsError(try export(entries))
    }

    func testRecoveryKeepsDistinctMediaOnlyVersions() throws {
        let a = JournalEntry(day: day, text: "", media: [try item()])
        var b = a
        b.media = [try item()]
        let first = try XCTUnwrap(JournalTransfer.recover([a], existing: [b]).first)
        let second = try XCTUnwrap(JournalTransfer.recover([b], existing: [a]).first)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.media, a.media)
        XCTAssertTrue(try JournalTransfer.recover([a], existing: [b, first]).isEmpty)
    }

    func testWriterRefusesTraversalDuplicatesAndExistingOutput() throws {
        let url = root.appendingPathComponent("test.zip")
        let zip = try JournalZIP(url: url)
        XCTAssertThrowsError(try JournalZIP(url: url))
        for name in ["../bad", "ok/../bad", "/bad", "a\\b", "ok//bad", "C:/bad"] {
            XCTAssertThrowsError(try zip.add(Data(), path: name))
        }
        try zip.add(Data(), path: "Journal.json")
        XCTAssertThrowsError(try zip.add(Data(), path: "journal.json"))
        try zip.finish()
    }
}
