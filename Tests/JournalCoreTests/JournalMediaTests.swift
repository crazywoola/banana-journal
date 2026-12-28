import Foundation
import SQLite3
import XCTest
@testable import JournalCore

final class JournalMediaTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var mediaFolder: URL { root.appendingPathComponent("Media") }
    private var source: URL { root.appendingPathComponent("旅行照片.PNG") }
    private let image = JournalMedia(filename: "\(UUID()).png")!
    private let video = JournalMedia(filename: "\(UUID()).mov")!
    private let day = "2026-12-27"
    private let manager = FileManager.default
    private let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2Y0AAAAASUVORK5CYII=")!

    override func setUpWithError() throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try manager.removeItem(at: root)
    }

    func testImportKeepsOriginalBytesAndDiscardsOnlyOwnCopy() throws {
        let bytes = png + Data(repeating: 42, count: 1_100_000)
        try bytes.write(to: source)
        let item = try JournalMedia.importFile(source, into: mediaFolder)
        XCTAssertTrue(item.filename.hasSuffix(".png"))
        XCTAssertFalse(item.filename.contains("旅行"))
        XCTAssertFalse(item.isVideo)
        XCTAssertTrue(video.isVideo)
        let file = try item.existingURL(in: mediaFolder)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: mediaFolder.path), [item.filename])
        try item.discard(in: mediaFolder)
        XCTAssertFalse(manager.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testMediaFilesAndParentsRejectLinksAndUnmanagedReplacements() throws {
        let alias = root.appendingPathComponent("copy.png")
        try png.write(to: source)
        try manager.createSymbolicLink(at: alias, withDestinationURL: source)
        XCTAssertThrowsError(try JournalMedia.importFile(alias, into: mediaFolder))
        try manager.removeItem(at: alias)
        try manager.linkItem(at: source, to: alias)
        XCTAssertThrowsError(try JournalMedia.importFile(alias, into: mediaFolder))
        try manager.removeItem(at: alias)
        try manager.createSymbolicLink(at: mediaFolder, withDestinationURL: root)
        XCTAssertThrowsError(try JournalMedia.importFile(source, into: mediaFolder))
        try manager.removeItem(at: mediaFolder)
        let item = try JournalMedia.importFile(source, into: mediaFolder)
        let file = item.url(in: mediaFolder)
        try manager.removeItem(at: file)
        try manager.createSymbolicLink(at: file, withDestinationURL: source)
        XCTAssertThrowsError(try item.discard(in: mediaFolder))
        XCTAssertThrowsError(try item.existingURL(in: mediaFolder))
        try manager.removeItem(at: file)
        try png.write(to: file)
        XCTAssertThrowsError(try item.discard(in: mediaFolder))
        XCTAssertEqual(try Data(contentsOf: file), png)
        XCTAssertEqual(try Data(contentsOf: source), png)
    }

    func testInvalidFilenamesAndDisguisedFilesCannotBecomeMedia() throws {
        for bad in ["../\(image.filename)", "\(image.filename).zip", "test.png", "\(UUID()).svg",
                    "/\(video.filename)", "\(UUID()).heic\0", "\(UUID()).png?path=other"] {
            XCTAssertNil(JournalMedia(filename: bad))
            let encoded = try JSONEncoder().encode(["filename": bad])
            XCTAssertThrowsError(try JSONDecoder().decode(JournalMedia.self, from: encoded))
        }
        try Data("not an image".utf8).write(to: source)
        XCTAssertThrowsError(try JournalMedia.importFile(source, into: mediaFolder))
        let movie = root.appendingPathComponent("video.mov")
        try png.write(to: movie)
        XCTAssertThrowsError(try JournalMedia.importFile(movie, into: mediaFolder))
        XCTAssertFalse(manager.fileExists(atPath: mediaFolder.path))
    }

    func testMarkdownAttachmentsRoundTripWithoutChangingSourceText() throws {
        let samples = ["", "第一行\r\n第二行\r", "\n\n", "<!-- bj-media -->",
                       "例子\n<!-- bj-media -->\n![图片](../Media/\(image.filename))",
                       "\\<!-- bj-media -->\n<!-- bj:\(UUID()) -->"]
        let rows = samples.map { JournalEntry(day: day, text: $0, media: [image, video]) }
        for prefix in ["../Media", "../../Media"] {
            let bytes = JournalMarkdownCodec.encode(rows, mediaPath: prefix)
            let decoded = try JournalMarkdownCodec.decode(bytes)
            XCTAssertEqual(decoded.map(\.id), rows.map(\.id))
            XCTAssertEqual(decoded.map { Data($0.text.utf8) }, rows.map { Data($0.text.utf8) })
            XCTAssertEqual(decoded.map(\.media), rows.map(\.media))
            let markdown = String(decoding: bytes, as: UTF8.self)
            XCTAssertTrue(markdown.contains("![图片](\(prefix)/\(image.filename))"))
            XCTAssertTrue(markdown.contains("[视频](\(prefix)/\(video.filename))"))
            if prefix == "../Media" { XCTAssertTrue(markdown.contains(rows[0].markdownWithMedia)) }
        }
        let raw = "![手写链接](../Media/\(image.filename))"
        let entry = JournalEntry(day: day, text: raw)
        let plain = try JournalMarkdownCodec.decode(JournalMarkdownCodec.encode([entry]))
        XCTAssertEqual(plain.first?.text, raw)
        XCTAssertEqual(plain.first?.media, [])
    }

    func testTrailingWhitespaceAfterMediaDoesNotChangeTheEntryOrIndex() throws {
        let disk = JournalDisk(directory: root)
        let entry = JournalEntry(day: day, text: "正文\n\n", media: [image, video])
        try disk.save([entry])
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        let index = root.appendingPathComponent("JournalIndex.json")
        let prior = try Data(contentsOf: index)
        let original = try Data(contentsOf: page)
        for whitespace in ["\n", "\r\n\r\n", " \t \n\n"] {
            let bytes = original + Data(whitespace.utf8)
            try bytes.write(to: page)
            XCTAssertEqual(try disk.load(), [entry])
            XCTAssertEqual(try Data(contentsOf: index), prior)
            XCTAssertEqual(try Data(contentsOf: page), bytes)
        }
    }

    func testIndentedMediaMarkerCannotSilentlyDetachExistingFilesOrConsumeExamples() throws {
        let disk = JournalDisk(directory: root)
        let entry = JournalEntry(day: day, text: "日记", media: [image])
        try disk.save([entry])
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        let index = root.appendingPathComponent("JournalIndex.json")
        let prior = try Data(contentsOf: index)
        let original = try String(contentsOf: page, encoding: .utf8)
        for indent in [" ", "\t", "    ", "\u{3000}"] {
            let edited = original.replacingOccurrences(of: "<!-- bj-media -->", with: indent + "<!-- bj-media -->")
            try Data(edited.utf8).write(to: page)
            XCTAssertThrowsError(try disk.load()) { error in
                XCTAssertTrue(error.localizedDescription.contains("bj-media"))
            }
            XCTAssertEqual(try Data(contentsOf: index), prior)
            XCTAssertEqual(try String(contentsOf: page, encoding: .utf8), edited)
            let example = indent + "<!-- bj-media -->\n![图片](../Media/\(image.filename))"
            for files in [[], [video]] {
                let note = JournalEntry(day: day, text: example, media: files)
                let loaded = try XCTUnwrap(JournalMarkdownCodec.decode(JournalMarkdownCodec.encode([note])).first)
                XCTAssertEqual(loaded.text, example)
                XCTAssertEqual(loaded.media, files)
            }
        }
        try Data(original.utf8).write(to: page)
        XCTAssertEqual(try disk.load(), [entry])
    }

    func testDamagedMediaFooterPreservesOriginalIndexUntilRepaired() throws {
        let disk = JournalDisk(directory: root)
        let entry = JournalEntry(day: day, text: "正文", media: [image])
        try disk.save([entry])
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        let index = root.appendingPathComponent("JournalIndex.json")
        let prior = try Data(contentsOf: index)
        let original = try Data(contentsOf: page)
        let prefix = "<!-- bj:\(entry.id) -->\n正文\n\n<!-- bj-media -->"
        for footer in ["", "\n\n", "\n![图片](../Media/损坏.png)\n", "\n![图片](../Media/\(image.filename))\n其他内容"] {
            let damaged = Data((prefix + footer).utf8)
            try damaged.write(to: page)
            XCTAssertThrowsError(try disk.load()) { error in
                XCTAssertTrue(error.localizedDescription.contains(self.day))
            }
            XCTAssertEqual(try Data(contentsOf: index), prior)
            XCTAssertEqual(try Data(contentsOf: page), damaged)
        }
        try original.write(to: page)
        XCTAssertEqual(try disk.load(), [entry])
        let literal = JournalEntry(id: entry.id, day: day, text: "<!-- bj-media -->")
        try JournalMarkdownCodec.encode([literal]).write(to: page)
        let edited = try XCTUnwrap(disk.load().first)
        XCTAssertEqual(edited.text, literal.text)
        XCTAssertTrue(edited.media.isEmpty)
    }

    func testMediaAloneSavesEditsAndRestoresFromTrash() throws {
        let disk = JournalDisk(directory: root)
        XCTAssertEqual(disk.mediaDirectory.path, mediaFolder.path)
        let page = disk.markdownDirectory.appendingPathComponent(day + ".md")
        var entry = JournalEntry(day: day, text: "", media: [image])
        try disk.save([entry])
        XCTAssertEqual(try JournalDisk(directory: root).load(), [entry])
        entry.media = [video]
        try disk.save([entry])
        XCTAssertTrue(try String(contentsOf: page, encoding: .utf8).contains(video.filename))
        XCTAssertEqual(try disk.load(), [entry])
        entry.deletedAt = Date()
        try disk.save([entry])
        XCTAssertFalse(manager.fileExists(atPath: page.path))
        XCTAssertEqual(try disk.load(), [entry])
        entry.deletedAt = nil
        try disk.save([entry])
        XCTAssertEqual(try disk.load(), [entry])
        let edited = JournalEntry(id: entry.id, day: day, text: "", media: [image])
        try JournalMarkdownCodec.encode([edited]).write(to: page)
        XCTAssertEqual(try disk.load().first?.media, [image])
    }

    func testLegacyJSONDraftAndEditedDraftWithMedia() throws {
        let old = JournalEntry(day: day, text: "旧版")
        let data = try JournalDisk.encode([old])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"media\""))
        XCTAssertTrue(try XCTUnwrap(JournalDisk.decode(data).first).media.isEmpty)
        var draft = JournalDraft()
        let disk = JournalDisk(directory: root)
        try disk.saveDraft(draft)
        XCTAssertTrue(try disk.loadDraft().media.isEmpty)
        draft.media.append(image)
        draft.edit = JournalEntry(day: day, text: "编辑", media: [video])
        try disk.saveDraft(draft)
        XCTAssertEqual(try disk.loadDraft(), draft)
        let restored = try JournalDisk.decode(JournalDisk.encode([old, XCTUnwrap(draft.edit)]))
        XCTAssertEqual(restored.map(\.media), [[], [video]])
    }

    func testSQLiteV1UpgradesAndIndexesOnlyBodyText() throws {
        let sqlite = root.appendingPathComponent("local.sqlite")
        let old = JournalEntry(day: day, text: "日记 #出发")
        let v1 = try JournalDatabase.encode([old])
        try v1.write(to: sqlite)
        let current = try JournalDatabase(url: sqlite)
        try current.update([old])
        XCTAssertEqual(try current.search("日记"), [old.id])
        let version = { () throws -> Int32 in
            let query = try DatabaseStatement(current.db, "PRAGMA user_version")
            XCTAssertTrue(try query.next())
            return sqlite3_column_int(query.raw, 0)
        }
        XCTAssertEqual(try version(), 1)
        var updated = old
        updated.media = [video, image]
        try manager.createDirectory(at: mediaFolder, withIntermediateDirectories: false)
        try png.write(to: image.url(in: mediaFolder))
        var invalid = updated
        invalid.createdAt = Date(timeIntervalSinceReferenceDate: .infinity)
        XCTAssertThrowsError(try current.update([invalid]))
        XCTAssertEqual(try version(), 1)
        XCTAssertEqual(try current.search("日记"), [old.id])
        let noText = JournalEntry(day: day, text: "", media: [image])
        try current.update([updated, noText])
        XCTAssertEqual(try version(), 2)
        XCTAssertEqual(try current.search("出发"), [old.id])
        XCTAssertEqual(try current.search(image.filename), [])
        XCTAssertEqual(try current.search("视频"), [])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: sqlite)), [updated, noText])
        let v2 = try JournalDatabase.encode([updated, noText])
        XCTAssertEqual(try JournalDatabase.decode(v2), [updated, noText])
        XCTAssertNil(v2.range(of: png))
        try current.update([old])
        XCTAssertEqual(try JournalDatabase.decode(Data(contentsOf: sqlite)), [old])
        XCTAssertEqual(try JournalDatabase.decode(v1), [old])
    }

    func testFileSnapshotsAreStandaloneAndReadOnly() throws {
        let target = root.appendingPathComponent("备份 100% & #1.sqlite.bak")
        let row = JournalEntry(day: day, text: "快照", media: [image])
        try JournalDatabase.writeSnapshot([row], to: target)
        let original = try Data(contentsOf: target)
        XCTAssertThrowsError(try JournalDatabase.writeSnapshot([], to: target))
        try manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: target.path)
        XCTAssertEqual(try JournalDatabase.readSnapshot(at: target), [row])
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path), [target.lastPathComponent])
        let alias = root.appendingPathComponent("alias.sqlite")
        try manager.createSymbolicLink(at: alias, withDestinationURL: target)
        XCTAssertThrowsError(try JournalDatabase.readSnapshot(at: alias))
        try Data().write(to: URL(fileURLWithPath: target.path + "-wal"))
        XCTAssertThrowsError(try JournalDatabase.readSnapshot(at: target))
    }
}
