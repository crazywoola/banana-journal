import Foundation
import XCTest
@testable import JournalCore

final class FolderMediaTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var cloud: URL { root.appendingPathComponent("Library") }
    private var shared: URL { cloud.appendingPathComponent("Media") }
    private var mac: URL { root.appendingPathComponent("Mac/Media") }
    private var phone: URL { root.appendingPathComponent("Phone/Media") }
    private let a = UUID(), b = UUID()
    private let day = "2026-03-17"
    private let photo = JournalMedia(filename: "11111111-1111-4111-8111-111111111111.png")!
    private let movie = JournalMedia(filename: "22222222-2222-4222-8222-222222222222.mp4")!
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR8kAAAAASUVORK5CYII=")!
    private var video: Data {
        // A synthetic ISO BMFF header and a payload spanning more than one I/O chunk.
        Data([0, 0, 0, 20]) + Data("ftypisom".utf8) + Data(repeating: 42, count: 1_128_000)
    }

    override func setUpWithError() throws {
        for folder in [cloud, mac, phone.deletingLastPathComponent()] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: root)
    }

    private func entry(_ files: [JournalMedia]) -> JournalEntry {
        JournalEntry(day: day, text: "旅行", media: files)
    }

    private func exchange(_ entries: [JournalEntry], _ id: UUID) throws -> [JournalEntry] {
        try FolderSync.exchange(entries, in: cloud, replica: id, mediaDirectory: id == a ? mac : phone).entries
    }

    private func page(_ id: UUID) -> URL { cloud.appendingPathComponent("Journals/\(id)/\(day).md") }
    private func database(_ id: UUID) -> URL { cloud.appendingPathComponent("Database/journal-\(id).sqlite") }
    private func inode(_ url: URL) throws -> Int {
        try XCTUnwrap(fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int)
    }

    func testBidirectionalNewDeviceMediaOnlyEditsNoOpAndRepair() throws {
        try png.write(to: photo.url(in: mac))
        try FolderSync.markManagedMedia(photo, in: mac)
        let hidden = mac.appendingPathComponent("private.jpg")
        try png.write(to: hidden)
        let first = try exchange([entry([photo])], a)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: shared.path), [photo.filename])
        XCTAssertEqual(try Data(contentsOf: photo.url(in: shared)), png)
        XCTAssertTrue(try String(contentsOf: page(a), encoding: .utf8).contains("../../Media/\(photo.filename)"))
        var second = try exchange([], b)
        XCTAssertEqual(second, first)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: phone)), png)
        try video.write(to: movie.url(in: phone))
        try FolderSync.markManagedMedia(movie, in: phone)
        second[0].media.append(movie)
        second = try exchange(second, b)
        let merged = try exchange(first, a)
        XCTAssertEqual(merged, second)
        XCTAssertTrue(try String(contentsOf: page(a), encoding: .utf8).contains("../../Media/\(movie.filename)"))
        XCTAssertEqual(try Data(contentsOf: movie.url(in: mac)), video)
        let paths = [photo.url(in: phone), movie.url(in: shared), movie.url(in: mac), page(a), database(a)]
        let before = try paths.map(inode)
        _ = try exchange(merged, a)
        XCTAssertEqual(try paths.map(inode), before)
        try fm.removeItem(at: movie.url(in: mac))
        try fm.removeItem(at: photo.url(in: shared))
        _ = try exchange(merged, a)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: mac)), video)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: shared)), png)
    }

    func testTrashAndRemovingMediaPreserveBackups() throws {
        try png.write(to: photo.url(in: mac))
        try FolderSync.markManagedMedia(photo, in: mac)
        var saved = try exchange([entry([photo])], a)
        saved[0].deletedAt = Date()
        saved = try exchange(saved, a)
        XCTAssertFalse(fm.fileExists(atPath: page(a).path))
        XCTAssertEqual(try exchange([], b), saved)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: phone)), png)
        saved[0].deletedAt = nil
        saved[0].media = []
        saved[0].modifiedAt.addTimeInterval(10)
        _ = try exchange(saved, a)
        XCTAssertFalse(try String(contentsOf: page(a), encoding: .utf8).contains(photo.filename))
        XCTAssertEqual(try Data(contentsOf: photo.url(in: shared)), png)
    }

    func testConcurrentAttachmentChangesPreserveBothVersions() throws {
        let base = try exchange([entry([])], a)
        var left = base, right = base
        left[0].media = [photo]
        right[0].media = [movie]
        try png.write(to: photo.url(in: mac))
        try fm.createDirectory(at: phone, withIntermediateDirectories: false)
        try video.write(to: movie.url(in: phone))
        try FolderSync.markManagedMedia(photo, in: mac)
        try FolderSync.markManagedMedia(movie, in: phone)
        left = try exchange(left, a)
        let change = try FolderSync.exchange(right, in: cloud, replica: b, mediaDirectory: phone)
        XCTAssertEqual(change.conflicts, 1)
        XCTAssertEqual(Set(change.entries.map(\.media)), [[photo], [movie]])
        XCTAssertEqual(try exchange(left, a), change.entries)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: phone)), png)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: mac)), video)
    }

    func testMissingMediaCannotPublishOrReadUnrelatedLocalFiles() throws {
        let record = entry([photo])
        XCTAssertThrowsError(try exchange([record], a))
        XCTAssertFalse(fm.fileExists(atPath: database(a).path))
        XCTAssertFalse(fm.fileExists(atPath: page(a).path))
        try png.write(to: photo.url(in: mac))
        try JournalDatabase.encode([record]).write(to: database(b))
        XCTAssertThrowsError(try exchange([], a))
        XCTAssertFalse(fm.fileExists(atPath: photo.url(in: shared).path))
        XCTAssertFalse(fm.fileExists(atPath: database(a).path))
        XCTAssertThrowsError(try FolderSync.exchange([], in: cloud, replica: a))
    }

    func testSameLengthConflictAfterSuccessfulTransferNeverOverwritesEitherSide() throws {
        try video.write(to: movie.url(in: mac))
        try FolderSync.markManagedMedia(movie, in: mac)
        let saved = try exchange([entry([movie])], a)
        var altered = video
        altered[altered.count - 1] = 3
        try altered.write(to: movie.url(in: shared))
        var edit = saved
        edit[0].text = "变更"
        let originalPage = try Data(contentsOf: page(a))
        XCTAssertThrowsError(try exchange(edit, a))
        XCTAssertEqual(try Data(contentsOf: page(a)), originalPage)
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: database(a))), saved)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: mac)), video)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: shared)), altered)
    }

    func testSyncNeverUploadsAValidButReplacedUnmarkedOriginal() throws {
        let source = root.appendingPathComponent("private.png")
        try png.write(to: source)
        let item = try JournalMedia.importFile(source, into: mac)
        let record = entry([item])
        let saved = try exchange([record], a)
        try fm.removeItem(at: item.url(in: shared))
        try fm.removeItem(at: item.url(in: mac))
        try png.write(to: item.url(in: mac))
        XCTAssertThrowsError(try exchange(saved, a))
        XCTAssertFalse(fm.fileExists(atPath: item.url(in: shared).path))
        XCTAssertEqual(try Data(contentsOf: item.url(in: mac)), png)
        try fm.createDirectory(at: phone, withIntermediateDirectories: false)
        try png.write(to: item.url(in: phone))
        XCTAssertThrowsError(try exchange([record], b))
        XCTAssertFalse(fm.fileExists(atPath: database(b).path))
    }

    func testReadOnlyArchiveRestoreChecksAllSourcesAndExistingTargets() throws {
        let record = entry([photo])
        XCTAssertThrowsError(try FolderSync.restoreMedia(for: [record], from: cloud, to: phone))
        XCTAssertFalse(fm.fileExists(atPath: shared.path))
        try fm.createDirectory(at: shared, withIntermediateDirectories: false)
        try png.write(to: photo.url(in: shared))
        try Data("unrelated".utf8).write(to: movie.url(in: shared))
        XCTAssertThrowsError(try FolderSync.restoreMedia(for: [entry([photo, movie])], from: cloud, to: phone))
        XCTAssertFalse(fm.fileExists(atPath: movie.url(in: phone).path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: phone.path).isEmpty)
        let installed = try FolderSync.restoreMedia(for: [record], from: cloud, to: phone)
        XCTAssertEqual(Set(installed.keys), [photo])
        let folder = try XCTUnwrap(WorkspaceReset.Directory(phone))
        XCTAssertEqual(try folder.version(photo.filename), installed[photo])
        XCTAssertTrue(try FolderSync.restoreMedia(for: [record], from: cloud, to: phone).isEmpty)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: phone)), png)
        let external = Data("another file".utf8)
        try external.write(to: photo.url(in: phone))
        XCTAssertThrowsError(try FolderSync.restoreMedia(for: [record], from: cloud, to: phone))
        XCTAssertEqual(try Data(contentsOf: photo.url(in: phone)), external)
        XCTAssertEqual(try Data(contentsOf: photo.url(in: shared)), png)
        XCTAssertThrowsError(try FolderSync.restoreMedia(for: [record], from: cloud, to: shared))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: cloud.path), ["Media"])
    }

    func testFailedSecondDownloadPreservesEarlierFilesAndPublishesNoBrokenLinks() throws {
        try fm.createDirectory(at: shared, withIntermediateDirectories: false)
        try fm.createDirectory(at: phone, withIntermediateDirectories: false)
        try png.write(to: photo.url(in: shared))
        try png.write(to: photo.url(in: phone))
        let existing = try inode(photo.url(in: phone))
        try Data("broken".utf8).write(to: movie.url(in: shared))
        let record = entry([photo, movie])
        try fm.createDirectory(at: cloud.appendingPathComponent("Database"), withIntermediateDirectories: false)
        try JournalDatabase.encode([record]).write(to: database(a))
        XCTAssertThrowsError(try exchange([], b))
        XCTAssertEqual(try inode(photo.url(in: phone)), existing)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: phone.path), [photo.filename])
        XCTAssertFalse(fm.fileExists(atPath: page(b).path))
        XCTAssertFalse(fm.fileExists(atPath: database(b).path))
        try video.write(to: movie.url(in: shared))
        XCTAssertEqual(try exchange([], b).first?.media, record.media)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: phone)), video)
    }

    func testResetPreservesExternallyModifiedOriginalAndRemovesDraftOnlyMedia() throws {
        let disk = JournalDisk(directory: mac.deletingLastPathComponent())
        try png.write(to: photo.url(in: mac))
        try FolderSync.markManagedMedia(photo, in: mac)
        let file = try FileHandle(forWritingTo: photo.url(in: mac))
        try file.seekToEnd()
        try file.write(contentsOf: Data("external".utf8))
        try file.close()
        try video.write(to: movie.url(in: mac))
        try FolderSync.markManagedMedia(movie, in: mac)
        var draft = JournalDraft()
        draft.media = [movie]
        try disk.saveDraft(draft)
        try disk.resetWorkspace()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: mac.path), [photo.filename])
        XCTAssertEqual(try Data(contentsOf: photo.url(in: mac)), png + Data("external".utf8))
    }

    func testLinkedFoldersAndFilesAreRejectedBeforePublication() throws {
        let original = root.appendingPathComponent("other.png")
        try png.write(to: original)
        let record = entry([photo])
        try fm.createSymbolicLink(at: photo.url(in: mac), withDestinationURL: original)
        XCTAssertThrowsError(try exchange([record], a))
        try fm.removeItem(at: photo.url(in: mac))
        try fm.linkItem(at: original, to: photo.url(in: mac))
        XCTAssertThrowsError(try exchange([record], a))
        try fm.removeItem(at: photo.url(in: mac))
        try png.write(to: photo.url(in: mac))
        try fm.createSymbolicLink(at: photo.url(in: shared), withDestinationURL: original)
        XCTAssertThrowsError(try exchange([record], a))
        XCTAssertFalse(fm.fileExists(atPath: database(a).path))
        let link = root.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try FolderSync.exchange([record], in: link.appendingPathComponent("Library"), replica: a, mediaDirectory: mac))
        XCTAssertEqual(try Data(contentsOf: original), png)
    }

    func testResetPreservesUnmarkedReplacementsDespiteIndexAndDraftReferences() throws {
        let disk = JournalDisk(directory: mac.deletingLastPathComponent())
        let file = root.appendingPathComponent("source.png")
        try png.write(to: file)
        let replaced = try JournalMedia.importFile(file, into: mac)
        let managed = try JournalMedia.importFile(file, into: mac)
        try disk.save([entry([replaced, managed])])
        var draft = JournalDraft()
        draft.media = [replaced, movie]
        try disk.saveDraft(draft)
        try fm.removeItem(at: replaced.url(in: mac))
        let personal = Data("unrelated user file".utf8)
        try personal.write(to: replaced.url(in: mac))
        try video.write(to: movie.url(in: mac))
        try disk.resetWorkspace()
        XCTAssertTrue(try disk.load().isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: managed.url(in: mac).path))
        XCTAssertEqual(try Data(contentsOf: replaced.url(in: mac)), personal)
        XCTAssertEqual(try Data(contentsOf: movie.url(in: mac)), video)
    }

    func testResetRemovesOnlyManagedMediaAndKeepsTheCloudIntact() throws {
        let disk = JournalDisk(directory: root.appendingPathComponent("Support"),
                               markdownDirectory: mac.deletingLastPathComponent().appendingPathComponent("Journals"))
        let record = entry([photo])
        try png.write(to: photo.url(in: mac))
        try FolderSync.markManagedMedia(photo, in: mac)
        try disk.save([record])
        _ = try exchange([record], a)
        try video.write(to: movie.url(in: mac))
        try FolderSync.markManagedMedia(movie, in: mac)
        let unrelated = mac.appendingPathComponent("\(UUID()).jpg")
        try png.write(to: unrelated)
        try disk.resetWorkspace()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: mac.path), [unrelated.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: photo.url(in: shared)), png)
        XCTAssertTrue(try disk.load().isEmpty)
        let restored = try exchange([], a)
        XCTAssertEqual(restored.first?.media, [photo])
        XCTAssertEqual(try Data(contentsOf: photo.url(in: mac)), png)
        try disk.resetWorkspace()
        XCTAssertFalse(fm.fileExists(atPath: photo.url(in: mac).path))
        XCTAssertEqual(try Data(contentsOf: unrelated), png)
    }

    func testResetRollsBackStagedMediaAndRejectsLinks() throws {
        let disk = JournalDisk(directory: mac.deletingLastPathComponent())
        try disk.save([entry([photo])])
        let stage = disk.directory.appendingPathComponent(".WorkspaceReset")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        try png.write(to: stage.appendingPathComponent("media-" + photo.filename))
        _ = try disk.load()
        XCTAssertEqual(try Data(contentsOf: photo.url(in: mac)), png)
        try fm.createSymbolicLink(at: movie.url(in: mac), withDestinationURL: photo.url(in: mac))
        XCTAssertThrowsError(try disk.resetWorkspace())
        XCTAssertEqual(try Data(contentsOf: photo.url(in: mac)), png)
        XCTAssertEqual(try disk.load().count, 1)
    }

    func testInterruptedCleanupKeepsSubstitutedStagedMedia() throws {
        let disk = JournalDisk(directory: mac.deletingLastPathComponent())
        let stage = disk.directory.appendingPathComponent(".WorkspaceResetCommitted")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        let foreign = stage.appendingPathComponent("media-" + photo.filename)
        try png.write(to: foreign)
        XCTAssertThrowsError(try disk.load()) { error in
            XCTAssertEqual(error as? WorkspaceResetError, .recoveryPending)
        }
        XCTAssertEqual(try Data(contentsOf: foreign), png)
    }
}
