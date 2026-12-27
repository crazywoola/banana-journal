import XCTest
@testable import JournalCore

final class JournalReferenceTests: XCTestCase {
    private let first = JournalEntry(day: "2024-02-29", text: "Quiet morning #朝 [[阅读]]")
    private let second = JournalEntry(day: "2026-01-05", text: "Afternoon #Café")

    func testDayLinkWithUUIDIsPortableAndDoesNotCopyPrivateText() throws {
        let token = JournalReference.markdown(for: first)
        XCTAssertTrue(token.hasPrefix("[↗ 2024-02-29 "))
        XCTAssertTrue(token.hasSuffix("](2024-02-29.md#bj-\(first.id))"))
        XCTAssertFalse(token.contains("Quiet"))
        let entry = JournalEntry(day: second.day, text: "🌿 \(token) #散步 [[今日]]")
        XCTAssertEqual(entry.topics, ["今日"])
        XCTAssertEqual(entry.tags, ["散步"])
        let body = try JournalMarkdownCodec.decode(JournalMarkdownCodec.encode([entry]))
        XCTAssertEqual(body.first?.text, entry.text)
        XCTAssertEqual(JournalReference.targets(in: try XCTUnwrap(body.first?.text)), [first.id])
        let preview = MarkdownInline.render(entry.text)
        XCTAssertFalse(String(preview.characters).contains(first.id.uuidString))
        XCTAssertEqual(preview.runs.compactMap(\.link).compactMap(JournalReference.target(for:)), [first.id])
    }

    func testCodeImagesEscapesAndDuplicateLinks() {
        let a = JournalReference.markdown(for: first), b = JournalReference.markdown(for: second)
        XCTAssertEqual(JournalReference.targets(in: "\(b)\(a)\(a)\n\(b)"), [second.id, first.id])
        XCTAssertEqual(JournalReference.targets(in: "\\\(a) !\(a) `\(a)`\n~~~\n\(a)\n~~~\n\(b)"), [second.id])
        XCTAssertEqual(JournalReference.targets(in: "\(a.lowercased()) \(a)"), [first.id])
        XCTAssertEqual(JournalReference.targets(in: String(repeating: "例", count: 50_000) + a), [first.id])
    }

    func testOnlyStrictRelativeDateReferencesSurviveMarkdownPolicy() {
        let path = "2024-02-29.md#bj-\(first.id)"
        for url in ["file:///" + path, "https://outside.invalid/" + path, "../" + path, "/" + path,
                    "2025-02-29.md#bj-\(first.id)", "2024-02-29.md#bj-invalid", path + "?q=1",
                    "//evil.invalid/" + path, "journal-entry://open/\(first.id)"] {
            let source = "[Example](\(url))"
            XCTAssertTrue(JournalReference.targets(in: source).isEmpty, url)
            XCTAssertFalse(MarkdownInline.render(source).runs.compactMap(\.link).contains {
                JournalReference.target(for: $0) != nil
            }, url)
        }
    }

    func testBothSnapshotFormatsAndMarkdownReindexPreserveTargets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var source = second
        source.text += " " + JournalReference.markdown(for: first)
        let entries = [source, first]
        for bytes in [try JournalDisk.encode(entries), try JournalDatabase.encode(entries)] {
            let incoming = try JournalDatabase.decode(bytes)
            let imported = try JournalTransfer(existing: [], incoming: incoming).additions
            let store = JournalDisk(directory: root.appendingPathComponent(UUID().uuidString))
            try store.save(imported)
            let fresh = JournalDisk(directory: root.appendingPathComponent(UUID().uuidString),
                                    markdownDirectory: store.markdownDirectory)
            let rebuilt = try fresh.load()
            let saved = try XCTUnwrap(rebuilt.first { $0.id == source.id })
            let target = try XCTUnwrap(rebuilt.first { $0.id == first.id })
            XCTAssertEqual(JournalReference.targets(in: saved.text), [target.id])
            XCTAssertEqual(target.text, first.text)
        }
    }

    func testBackupRecoveryRemapsOnlyLiveLinksAndPreservesCycles() throws {
        var a = first, b = second
        let aLink = JournalReference.markdown(for: a), bLink = JournalReference.markdown(for: b)
        a.text = "🍌 \(bLink)\n\(bLink)\n\u{60}\(bLink)\u{60}\n~~~\n\(bLink)\n~~~"
        b.text = "回到 \(aLink)"
        let snapshot = try JournalDatabase.decode(JournalDatabase.encode([a, b]))
        let copies = try JournalTransfer.recover(snapshot, existing: [])
        let newA = try XCTUnwrap(copies.first { $0.day == a.day })
        let newB = try XCTUnwrap(copies.first { $0.day == b.day })
        XCTAssertNotEqual(a.id, newA.id)
        XCTAssertEqual(JournalReference.targets(in: newA.text), [newB.id])
        XCTAssertEqual(JournalReference.targets(in: newB.text), [newA.id])
        XCTAssertTrue(newA.text.hasSuffix("\u{60}\(bLink)\u{60}\n~~~\n\(bLink)\n~~~"))
        XCTAssertTrue(try JournalTransfer.recover(snapshot, existing: copies).isEmpty)
        let partial = try JournalTransfer.recover(snapshot, existing: [newA])
        XCTAssertEqual(partial, [newB])
        let untouched = try JournalTransfer.recover(snapshot, existing: [a])
        XCTAssertEqual(untouched.map(\.text), [b.text])
    }
}
