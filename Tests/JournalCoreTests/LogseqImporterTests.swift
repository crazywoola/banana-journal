import Foundation
import XCTest
@testable import JournalCore

final class LogseqImporterTests: XCTestCase {
    private let graph = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var journals: URL { graph.appendingPathComponent("journals", isDirectory: true) }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: journals, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: graph)
    }

    private func write(_ text: String, name: String = "2024_02_29.md") throws {
        try text.write(to: journals.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func plan(_ entries: [JournalEntry] = []) throws -> LogseqPlan {
        try LogseqImporter.read(folder: graph).plan(existing: entries, now: now)
    }

    func testBackgroundProgressCountsOnlyCandidatesAndIncludesFailures() async throws {
        try write("- 记录\n- 第二条")
        try write("* 另一日", name: "2024_03_01.org")
        try write("- 无效日期", name: "2024_13_01.md")
        try write("无关", name: "notes.txt")
        try write("隐藏", name: ".2024_03_03.md")
        let url = graph
        let samples = JournalProgressSamples()
        let plan = try await Task.detached {
            let batch = try LogseqImporter.read(folder: url) { samples.record($0, $1) }
            return batch.plan(existing: [])
        }.value
        XCTAssertEqual(plan.added, 3)
        XCTAssertEqual(plan.issues.count, 1)
        XCTAssertEqual(samples.values, [[0, 3], [1, 3], [2, 3], [3, 3]])
    }

    func testBothFolderSelectionsReadOnlyDatedJournalsInOrder() throws {
        try write("- 春天\n- [[见面]] #好心情")
        try write("* 早安", name: "2023-12-01.ORG")
        try write("- 不导入", name: "2023-12-01.txt")
        try "不导入".write(to: graph.appendingPathComponent("2024_01_01.md"), atomically: true, encoding: .utf8)
        let first = try plan()
        XCTAssertEqual(first.entries.map(\.day), ["2023-12-01", "2024-02-29", "2024-02-29"])
        XCTAssertEqual(first.entries.map(\.text), ["早安", "春天", "[[见面]] #好心情"])
        XCTAssertTrue(first.entries.allSatisfy { $0.modifiedAt == now && $0.sourceHash != nil })
        let timestamps = first.entries.filter { $0.day == "2024-02-29" }.map(\.createdAt)
        XCTAssertGreaterThan(try XCTUnwrap(timestamps.first), try XCTUnwrap(timestamps.last))
        let batch = try LogseqImporter.read(folder: journals)
        XCTAssertEqual(batch.plan(existing: [], now: now).entries, first.entries)
        let second = batch.plan(existing: first.entries)
        XCTAssertTrue(second.entries.isEmpty)
        XCTAssertEqual(second.skipped, 3)
        XCTAssertTrue(second.issues.isEmpty)
    }

    func testLocalEditsAndDeletionsSurviveRemoteChangesAndRetainMetadata() throws {
        try write("- 旧版\n- 已改\n- 已删\n- 未变")
        var local = try plan().entries
        guard local.count == 4 else { return XCTFail("Expected one entry per block") }
        local[0].mood = "☀️"
        local[0].isStarred = true
        local[0].syncHistory = ["sync"]
        local[1].text = "本地"
        local[2].deletedAt = now
        local[3].text = "仅本地"
        try write("- 新版\n- 来源也改了\n- 已删也改了\n- 未变")
        let result = try plan(local)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.conflicts, 2)
        let change = try XCTUnwrap(result.entries.first)
        XCTAssertEqual(change.text, "新版")
        XCTAssertEqual(change.mood, "☀️")
        XCTAssertTrue(change.isStarred)
        XCTAssertEqual(change.syncHistory, ["sync"])
        XCTAssertEqual(change.id, local[0].id)
        local[0] = change
        XCTAssertTrue(try plan(local).entries.isEmpty)
    }

    func testIdenticalBlocksAndInsertionsDoNotOverwriteOrDuplicateEarlierEntries() throws {
        try write("- A\n- A\n- B")
        let prior = try plan().entries
        XCTAssertEqual(Set(prior.map(\.id)).count, 3)
        try write("- 新\n- A\n- A\n- 中\n- B\n- 尾")
        let edits = try plan(prior)
        XCTAssertEqual(edits.added, 3)
        XCTAssertEqual(edits.skipped, 3)
        let all = prior + edits.entries
        let visible = all.sorted { $0.createdAt > $1.createdAt }
        XCTAssertEqual(visible.map(\.text), ["新", "A", "A", "中", "B", "尾"])
        XCTAssertTrue(try plan(all).entries.isEmpty)
        try write("- A")
        XCTAssertTrue(try plan(all).entries.isEmpty)
    }

    func testReusingOldTextAfterEditAllocatesANewID() throws {
        try write("- 茶")
        let original = try plan().entries
        try write("- 水")
        let revised = try plan(original).entries
        XCTAssertEqual(original.first?.id, revised.first?.id)
        try write("- 水\n- 茶")
        let addition = try plan(revised).entries
        XCTAssertEqual(addition.map(\.text), ["茶"])
        XCTAssertNotEqual(addition.first?.id, revised.first?.id)
        XCTAssertTrue(try plan(revised + addition).entries.isEmpty)
    }

    func testAppendOnlyReimportDoesNotTurnAnUnacceptedEditIntoANewEntry() throws {
        try write("- A\n- B\n- C")
        let original = try plan().entries
        try write("- B\n- N\n- C2")
        let first = try plan(original)
        XCTAssertEqual(first.added, 1)
        XCTAssertEqual(first.updated, 1)
        let ids = Set(original.map(\.id))
        let additions = first.entries.filter { !ids.contains($0.id) }
        XCTAssertEqual(additions.map(\.text), ["N"])
        let current = original + additions
        let second = try plan(current)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.updated, 1)
        XCTAssertEqual(second.entries.first?.id, original.last?.id)
        XCTAssertEqual(second.entries.first?.text, "C2")
    }

    func testLocalAndSourceConvergeDuringAnInsertion() throws {
        try write("- A\n- A\n- B")
        var original = try plan().entries
        guard original.count == 3 else { return XCTFail("Missing prior blocks") }
        original[0].text = "A2"
        try write("- A2\n- A\n- B\n- C")
        let result = try plan(original)
        let ids = Set(original.map(\.id))
        let additions = result.entries.filter { !ids.contains($0.id) }
        XCTAssertEqual(additions.map(\.text), ["C"])
        XCTAssertEqual(try plan(original + additions).added, 0)
        try write("- A2\n- A2\n- A\n- B\n- C")
        let repeated = try plan(original + additions).entries.filter { !ids.contains($0.id) }
        XCTAssertEqual(repeated.map(\.text), ["A2"])
    }

    func testRepeatedTextKeepsItsSourceOccurrenceWhenOnlyTheAdditionIsAccepted() throws {
        try write("- A\n- B")
        let original = try plan().entries
        try write("- C\n- B\n- C")
        let result = try plan(original)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.updated, 1)
        let ids = Set(original.map(\.id))
        let added = result.entries.filter { !ids.contains($0.id) }
        let retry = try plan(original + added)
        XCTAssertEqual(retry.added, 0)
        XCTAssertEqual(retry.entries.map(\.id), [try XCTUnwrap(original.first).id])
        let accepted = retry.entries + original.dropFirst() + added
        XCTAssertEqual(accepted.filter { $0.text == "C" }.count, 2)
        XCTAssertTrue(try plan(accepted).entries.isEmpty)
    }

    func testAnEditAndAnAppendCanBeDistinguishedByAnUnchangedNeighbour() throws {
        try write("- A\n- B")
        let original = try plan().entries
        try write("- A2\n- B\n- C")
        let result = try plan(original)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.entries.first?.id, original.first?.id)

        // B moved to the front. A missing before B does not identify C after B.
        try write("- B\n- C")
        let moved = try plan(original)
        XCTAssertEqual(moved.added, 1)
        XCTAssertEqual(moved.updated, 0)
        XCTAssertEqual(moved.entries.map(\.text), ["C"])
    }

    func testExplicitLogseqIDCanFollowMovedAndEditedBlocks() throws {
        let id = UUID().uuidString
        try write("- 早上\n  id:: \(id)\n- 晚上")
        let prior = try plan().entries
        try write("- 晚上\n- 中午\n- 清晨\n  id:: \(id)")
        let result = try plan(prior)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.entries.last?.id, prior.first?.id)
    }

    func testInvalidFilesAndLinksDoNotExposeOtherContent() throws {
        let other = graph.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let outside = other.appendingPathComponent("2024_01_01.md")
        try "私密内容".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: journals.appendingPathComponent("2024_01_01.md"),
                                                   withDestinationURL: outside)
        try FileManager.default.linkItem(at: outside, to: journals.appendingPathComponent("2024_01_02.md"))
        try write("无效日期", name: "2024_02_31.md")
        try Data([0xff]).write(to: journals.appendingPathComponent("2024_03_01.md"))
        let result = try plan()
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(result.issues.count, 4)
        XCTAssertThrowsError(try LogseqImporter.read(folder: other))
        let link = other.appendingPathComponent("journals")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: journals)
        XCTAssertThrowsError(try LogseqImporter.read(folder: other))
        XCTAssertThrowsError(try LogseqImporter.read(folder: link))
    }

    func testCloudPlaceholdersAreReportedWithoutImportingTheirContents() throws {
        try write("占位内容", name: ".2025_01_05.md.icloud")
        try write("- 已下载", name: "2025_01_06.md")
        try write("忽略", name: ".2025_01_07.md")
        let result = try plan()
        XCTAssertEqual(result.entries.map(\.text), ["已下载"])
        XCTAssertEqual(result.issues.count, 1)
        XCTAssertTrue(result.issues.first?.contains("2025_01_05.md") == true)
    }

    func testCodeSampleIDDoesNotConnectIndependentBlocks() throws {
        let example = UUID()
        let sample = "```md\nid:: \(example)\n```"
        try write("- \(sample)\n- 末尾")
        let original = try plan().entries
        XCTAssertFalse(try XCTUnwrap(original.first?.sourceID).contains("|id:"))
        try write("- 末尾\n- \(sample)\n- 真正的记录\n  id:: \(example)")
        let changes = try plan(original)
        XCTAssertEqual(changes.added, 1)
        XCTAssertEqual(changes.updated, 0)
        XCTAssertEqual(changes.skipped, 2)
    }

    func testPropertyFirstBlockRetainsIDWhenMovedAndEdited() throws {
        let id = UUID()
        try write("- id:: \(id)\n  今天\n- 明天")
        let original = try plan().entries
        try write("- 明天\n- id:: \(id)\n  改动")
        let changes = try plan(original)
        XCTAssertEqual(changes.added, 0)
        XCTAssertEqual(changes.updated, 1)
        XCTAssertEqual(changes.entries.first?.id, original.first?.id)
    }

    func testLegacyPropertyAndExampleSourceIDsRemainStable() throws {
        let explicit = UUID()
        let literal = UUID()
        let sample = "```md\nid:: \(literal)\n```"
        try write("- id:: \(explicit)\n  今天\n- \(sample)")
        var prior = try plan().entries
        guard prior.count == 2 else { return XCTFail("Expected two imported blocks") }
        // Simulate the original version's hash ID for a property-first block
        // and incorrect explicit ID for an example in a fenced block.
        let file = try XCTUnwrap(prior[0].sourceID?.split(separator: "|").first)
        prior[0].sourceID = "\(file)|\(try XCTUnwrap(prior[0].sourceHash)):1"
        prior[1].sourceID = "\(file)|id:\(literal)"
        XCTAssertTrue(try plan(prior).entries.isEmpty)
        var edited = prior
        edited[0].text = "本地继续写"
        XCTAssertTrue(try plan(edited).entries.isEmpty)
        try write("- \(sample)\n- id:: \(explicit)\n  改动\n- 真正的记录\n  id:: \(literal)")
        let changes = try plan(prior)
        XCTAssertEqual(changes.added, 1)
        XCTAssertEqual(changes.updated, 1)
        XCTAssertEqual(changes.skipped, 1)
        XCTAssertEqual(changes.entries.first?.id, prior[0].id)
        let merged = [prior[1]] + changes.entries
        XCTAssertTrue(try plan(merged).entries.isEmpty)
    }
}
