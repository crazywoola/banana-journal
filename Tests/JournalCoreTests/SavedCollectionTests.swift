import XCTest
@testable import JournalCore

final class SavedCollectionTests: XCTestCase {
    private func withShelf(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory.appendingPathComponent("SavedCollections.json"))
    }

    func testFiltersIntersectAndFollowChanges() throws {
        let image = try XCTUnwrap(JournalMedia(filename: UUID().uuidString + ".png"))
        var entry = JournalEntry(day: "2026-01-01", text: "白鹭 [[散步]]", media: [image], isStarred: true)
        let item = SavedCollection(name: " 河边  ", keyword: " 白鹭 ", topic: "[[散步]]",
                                   starred: true, withMedia: true).normalized
        XCTAssertEqual(item.name, "河边")
        XCTAssertEqual(item.keyword, "白鹭")
        XCTAssertEqual(item.topic, "散步")
        XCTAssertTrue(item.isValid)
        func included(_ entry: JournalEntry, topic: String = "散步", found: Bool = true) -> Bool {
            item.includes(entry, keywordMatches: found ? [entry.id] : []) { $0 == topic && $1 == entry.id }
        }
        XCTAssertTrue(included(entry))
        XCTAssertFalse(included(entry, topic: "散步/河边"))
        XCTAssertFalse(included(entry, found: false))
        entry.isStarred = false
        XCTAssertFalse(included(entry))
        entry.isStarred = true
        entry.media = []
        XCTAssertFalse(included(entry))
        entry.media = [image]
        entry.deletedAt = Date()
        XCTAssertFalse(included(entry))
    }

    func testDynamicCollectionRoundTripAndDeleteOnlyRules() throws {
        try withShelf { file in
            let note = file.deletingLastPathComponent().appendingPathComponent("test.md")
            let original = Data("随手写下的一段文字".utf8)
            try original.write(to: note)
            let item = SavedCollection(name: "阅读", topic: "＃读书").normalized
            XCTAssertEqual(item.topic, "读书")
            XCTAssertEqual(try CollectionShelf.read(at: file), [])
            try CollectionShelf.save([item], replacing: [], at: file)
            XCTAssertEqual(try CollectionShelf.read(at: file), [item])
            var edited = item
            edited.name = "最近在读"
            try CollectionShelf.save([edited], replacing: [item], at: file)
            XCTAssertThrowsError(try CollectionShelf.save([], replacing: [item], at: file))
            XCTAssertEqual(try CollectionShelf.read(at: file), [edited])
            try CollectionShelf.save([], replacing: [edited], at: file)
            XCTAssertEqual(try CollectionShelf.read(at: file), [])
            XCTAssertEqual(try Data(contentsOf: note), original)
        }
    }

    func testValidationAndDamagedFilesAreNotOverwritten() throws {
        try withShelf { file in
            let item = SavedCollection(name: "Books", starred: true)
            let duplicate = SavedCollection(name: "books", withMedia: true)
            XCTAssertThrowsError(try CollectionShelf.save([item, duplicate], replacing: [], at: file))
            XCTAssertThrowsError(try CollectionShelf.save([SavedCollection(name: "空")], replacing: [], at: file))
            XCTAssertThrowsError(try CollectionShelf.save([item, item], replacing: [], at: file))
            for data in [Data(), Data(#"{"version":2,"collections":[]}"#.utf8), Data(repeating: 32, count: 300_000)] {
                try data.write(to: file)
                XCTAssertThrowsError(try CollectionShelf.read(at: file))
                XCTAssertThrowsError(try CollectionShelf.save([item], replacing: [], at: file))
                XCTAssertEqual(try Data(contentsOf: file), data)
            }
        }
    }

    func testRefuseSymlinksAndHardLinks() throws {
        try withShelf { file in
            let other = file.deletingLastPathComponent().appendingPathComponent("private.json")
            let data = Data(#"{"version":1,"collections":[]}"#.utf8)
            try data.write(to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            XCTAssertThrowsError(try CollectionShelf.read(at: file))
            XCTAssertThrowsError(try CollectionShelf.save([], replacing: [], at: file))
            try FileManager.default.removeItem(at: file)
            try FileManager.default.linkItem(at: other, to: file)
            XCTAssertThrowsError(try CollectionShelf.read(at: file))
            XCTAssertThrowsError(try CollectionShelf.save([], replacing: [], at: file))
            XCTAssertEqual(try Data(contentsOf: other), data)
        }
    }
}
