import Foundation
import XCTest
@testable import JournalCore

final class FolderLibraryRootTests: XCTestCase {
    private let files = FileManager.default
    private let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var library: URL { parent.appendingPathComponent("蕉记", isDirectory: true) }

    override func setUpWithError() throws {
        try files.createDirectory(at: parent, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: parent)
    }

    @discardableResult
    private func directory(_ path: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(path, isDirectory: true)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func tree() throws -> [String] {
        try files.subpathsOfDirectory(atPath: parent.path).sorted()
    }

    private func rejectBoth(_ location: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try tree()
        for create in [false, true] {
            XCTAssertThrowsError(try FolderSync.libraryRoot(in: location, create: create), file: file, line: line)
        }
        XCTAssertEqual(try tree(), before, file: file, line: line)
    }

    func testMacAndPhoneFindOneLibraryBySelectingEitherLevel() throws {
        let target = try FolderSync.libraryRoot(in: parent, create: true)
        XCTAssertEqual(target, library)
        XCTAssertEqual(try tree(), [], "Planning creation must not create files")
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        let mac = try FolderSync.exchange([JournalEntry(day: "2026-12-28", text: "跨设备")],
                                          in: target, replica: UUID())
        let before = try tree()
        for selection in [parent, library] {
            for create in [false, true] {
                XCTAssertEqual(try FolderSync.libraryRoot(in: selection, create: create), library)
            }
        }
        XCTAssertEqual(try tree(), before)
        let picked = try FolderSync.libraryRoot(in: parent, create: false)
        let phone = try FolderSync.exchange([], in: picked, replica: UUID())
        XCTAssertEqual(phone.entries, mac.entries)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: parent.path), ["蕉记"])
        XCTAssertFalse(files.fileExists(atPath: library.appendingPathComponent("蕉记").path))
    }

    func testCreateReusesOnlyAnEmptyNamedTargetAndNeverNests() throws {
        try files.createDirectory(at: library, withIntermediateDirectories: false)
        try Data().write(to: library.appendingPathComponent(".DS_Store"))
        let before = try tree()
        for selection in [parent, library] {
            XCTAssertThrowsError(try FolderSync.libraryRoot(in: selection, create: false))
            XCTAssertEqual(try FolderSync.libraryRoot(in: selection, create: true), library)
        }
        XCTAssertEqual(try tree(), before)
        let original = Data("私人文件".utf8)
        let file = library.appendingPathComponent(".private")
        try original.write(to: file)
        try rejectBoth(library)
        try rejectBoth(parent)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testRealEmptyReplicaNeedsNoSnapshotOrMedia() throws {
        let root = try directory("私人日记", in: parent)
        let device = UUID()
        _ = try FolderSync.exchange([], in: root, replica: device)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.appendingPathComponent("Database").path), [])
        XCTAssertEqual(try FolderSync.libraryRoot(in: root, create: false), root)
        XCTAssertEqual(try FolderSync.libraryRoot(in: root, create: true), root)
        XCTAssertThrowsError(try FolderSync.libraryRoot(in: parent, create: false),
                             "A renamed library must be selected directly, never discovered recursively")
        try files.moveItem(at: root, to: library)
        XCTAssertEqual(try FolderSync.libraryRoot(in: parent, create: false), library)
    }

    func testIncompleteAndUnrelatedLayoutsDoNotBecomeLibraries() throws {
        try directory("Database", in: library)
        try rejectBoth(library)
        try rejectBoth(parent)
        try directory("Journals/\(UUID())", in: library)
        try directory("Backups/\(UUID())", in: library)
        for name in ["journal-not-a-uuid.sqlite", ".journal-not-a-uuid.sqlite.icloud",
                     "journal-\(UUID()).sqlite.bak", "Journal.sqlite"] {
            try Data().write(to: library.appendingPathComponent("Database/" + name))
        }
        try rejectBoth(library)
        try rejectBoth(parent)
    }

    func testMetadataDiscoveryAcceptsLegacyAndEvictedSnapshotsWithoutReadingBytes() throws {
        for location in ["Database", "BananaJournal Sync"] {
            let folder = try directory(location, in: library)
            for ext in ["json", "sqlite"] {
                let snapshot = "journal-\(UUID().uuidString.lowercased())." + ext
                for name in [snapshot, "." + snapshot + ".icloud"] {
                    let file = folder.appendingPathComponent(name)
                    let bytes = Data("metadata only".utf8)
                    try bytes.write(to: file)
                    let before = try tree()
                    XCTAssertEqual(try FolderSync.libraryRoot(in: parent, create: false), library)
                    XCTAssertEqual(try FolderSync.libraryRoot(in: library, create: false), library)
                    if location == "BananaJournal Sync" {
                        XCTAssertEqual(try FolderSync.libraryRoot(in: folder, create: false), folder)
                    }
                    XCTAssertEqual(try tree(), before)
                    XCTAssertEqual(try Data(contentsOf: file), bytes)
                    try files.removeItem(at: file)
                }
            }
            try files.removeItem(at: folder)
        }
    }

    func testDoNotCreateOverAnEvictedDirectory() throws {
        try Data().write(to: parent.appendingPathComponent(".蕉记.icloud"))
        try rejectBoth(parent)
    }

    func testDoNotGuessWhenBothLevelsContainALibrary() throws {
        try files.createDirectory(at: library, withIntermediateDirectories: false)
        _ = try FolderSync.exchange([], in: parent, replica: UUID())
        _ = try FolderSync.exchange([], in: library, replica: UUID())
        try rejectBoth(parent)
        XCTAssertEqual(try FolderSync.libraryRoot(in: library, create: false), library)
    }

    func testRejectManagedSubfoldersInsteadOfAscendingOrNesting() throws {
        let device = UUID()
        try files.createDirectory(at: library, withIntermediateDirectories: false)
        _ = try FolderSync.exchange([], in: library, replica: device)
        try directory("Media", in: library)
        for path in ["Database", "Journals", "Media", "Backups", "Journals/\(device)", "Backups/\(device)"] {
            try rejectBoth(library.appendingPathComponent(path, isDirectory: true))
        }
    }

    func testRejectFilesLinkedRootsAndLinkedAncestors() throws {
        let privateRoot = try directory("outside", in: parent)
        _ = try FolderSync.exchange([], in: privateRoot, replica: UUID())
        try Data().write(to: library)
        try rejectBoth(parent)
        try files.removeItem(at: library)
        try files.createSymbolicLink(at: library, withDestinationURL: privateRoot)
        try rejectBoth(parent)
        try rejectBoth(library)
        try directory("sub", in: privateRoot)
        try rejectBoth(library.appendingPathComponent("sub", isDirectory: true))
        XCTAssertThrowsError(try FolderSync.libraryRoot(in: URL(string: "https://example.com/library")!, create: true))
    }

    func testRejectLinkedDirectoriesAndSnapshotsBeforeAcceptingLocation() throws {
        let outside = try directory("outside", in: parent)
        let database = try directory("Database", in: library)
        let real = database.appendingPathComponent("journal-\(UUID()).sqlite")
        try Data().write(to: real)
        for name in ["Journals", "Backups", "Media", "BananaJournal Sync"] {
            let link = library.appendingPathComponent(name)
            try files.createSymbolicLink(at: link, withDestinationURL: outside)
            try rejectBoth(parent)
            try files.removeItem(at: link)
        }
        let unsafe = database.appendingPathComponent(".journal-\(UUID()).sqlite.icloud")
        let other = outside.appendingPathComponent("private")
        try Data().write(to: other)
        try files.createSymbolicLink(at: unsafe, withDestinationURL: other)
        try rejectBoth(library)
        try files.removeItem(at: unsafe)
        try files.linkItem(at: other, to: unsafe)
        try rejectBoth(library)
        try files.removeItem(at: unsafe)
        try files.removeItem(at: database)
        try files.createSymbolicLink(at: database, withDestinationURL: outside)
        try rejectBoth(parent)
    }
}
