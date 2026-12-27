import Foundation
import JournalCore

// Each test has independent ephemeral preferences. No registered suite, keychain,
// app scene, security-scoped bookmark, or sync operation is used by this runner.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    override func dictionaryRepresentation() -> [String: Any] { values }
}

private struct Failure: Error, CustomStringConvertible { let description: String }

@main @MainActor
private enum WorkspaceChecks {
    static var checks = 0
    static let files = FileManager.default
    static let day = "2026-01-01"
    static let replica = UUID().uuidString
    static let old = "former-workspace-marker"
    static let fresh = "new-workspace-marker"
    static let preferencesKeys = ["sync.folder", "sync.date", "sync.createdSubfolder"]
    static let customSettings = ["appearance", "writingSize", "writingSerif", "calendarOpen", "topicsOpen", "showMenuExtra"]

    static func expect(_ ok: Bool, _ description: String, line: Int = #line) throws {
        guard ok else { throw Failure(description: "line \(line): \(description)") }
        checks += 1
    }

    static func prefs() -> MemoryDefaults {
        let p = MemoryDefaults(suiteName: "workspace-check." + UUID().uuidString)!
        p.set(true, forKey: "preparedLibrary.v1")
        p.set("dark", forKey: "appearance")
        p.set(31, forKey: "writingSize")
        p.set(false, forKey: "writingSerif")
        p.set(true, forKey: "calendarOpen")
        p.set(false, forKey: "topicsOpen")
        p.set(false, forKey: "showMenuExtra")
        p.set(replica, forKey: "journal.folderSync.replicaID")
        p.set("preserve-me", forKey: "unrelated.setting")
        return p
    }

    static func seed(_ base: URL) throws -> JournalDisk {
        let disk = JournalDisk(directory: base)
        try disk.save([
            JournalEntry(day: day, text: old + " #测试 [[历史]]\n- [ ] 任务", mood: "😌", isStarred: true),
            JournalEntry(day: day, text: "untagged"),
            JournalEntry(day: day, text: "deleted " + old, deletedAt: Date())
        ])
        var draft = JournalDraft()
        draft.text = "stored " + old
        draft.day = day
        draft.mood = "😌"
        try disk.saveDraft(draft)
        try Data(#"{"text":"quick-draft","mood":"😌"}"#.utf8).write(to: base.appending(path: "QuickDraft.json"))
        return disk
    }

    static func waitForIndex(_ book: Notebook) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while book.searching || book.indexing || book.resettingWorkspace || book.savingBatch {
            if ContinuousClock.now > deadline { throw Failure(description: "Indexing did not settle") }
            try await Task.sleep(for: .milliseconds(10))
        }
        try expect(!book.indexIssue, "Search index failed")
    }

    static func expectRejected(_ book: Notebook, _ reason: String) async throws {
        do { try await book.resetWorkspace() } catch {
            try expect(!book.resettingWorkspace && !book.savingBatch, "Busy latch after " + reason)
            return
        }
        throw Failure(description: "Reset should reject " + reason)
    }

    // Exercise both old revisions queued before a close and those arriving late.
    static func staleSearch(_ root: URL) async throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        let index = SearchLibrary(directory: root)
        let db = root.appending(path: "Journal.sqlite")
        let first = JournalEntry(day: day, text: old)
        let next = JournalEntry(day: day, text: fresh)
        try await index.update([first], revision: 1, force: true)
        try expect(files.fileExists(atPath: db.path), "Old index not created")
        await index.close(through: 4)
        try files.removeItem(at: db)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for revision in 1...4 {
                group.addTask { try await index.update([first], revision: revision, force: true) }
            }
            try await group.waitForAll()
        }
        try expect(!files.fileExists(atPath: db.path), "Late old index recreated a removed database")
        try await index.update([next], revision: 5, force: true)
        try await index.update([first], revision: 3, force: true)
        let current = try JournalDatabase(url: db)
        try expect(try current.search(old).isEmpty, "Late old entries replaced the new index")
        try expect(try current.search(fresh) == [next.id], "New index is not searchable")
    }

    static func resetAndRestart(_ local: URL) async throws {
        let p = prefs()
        try InsightPreferences(provider: .deepSeek).save(in: p)
        p.set(true, forKey: "tagSyntax.v2")
        let disk = try seed(local)
        let damaged = local.appending(path: "Draft.json.damaged-" + UUID().uuidString)
        try Data("damaged old draft".utf8).write(to: damaged)
        let other = disk.markdownDirectory.appending(path: "README.md")
        try Data("non-journal".utf8).write(to: other)
        let book = Notebook(directory: local, preferences: p)
        try expect(!book.showSetup && book.mode == .local && !book.readOnly, "Injection did not create an isolated library")
        try expect(book.entries.count == 3 && !book.tasks.isEmpty && !book.unfiled.isEmpty && !book.topics.isEmpty,
                   "Synthetic fixture did not populate the catalog")
        let workspace = book.workspaceID
        let oldDraft = book.draft.id
        book.openPage(.graph)
        book.select(.topic("测试"))
        book.openPage(.discovery)
        book.query = old
        book.newestFirst = false
        book.sidebarHidden = true
        book.moodFilter = "😌"
        book.draft.text = "pending " + old
        try expect(book.indexing && book.searching, "The test must reset with queued indexing and search")
        try await book.resetWorkspace()
        // Cross the delayed draft and query deadlines, then inspect disk and memory.
        try await Task.sleep(for: .milliseconds(350))
        try await waitForIndex(book)
        book.flushDraft()
        try expect(InsightPreferences.load(in: book.insightDefaults) == InsightPreferences(),
                   "The previous AI destination survived a reset")
        try expect(!p.bool(forKey: "tagSyntax.v2") && p.bool(forKey: "tagSyntax.v3"),
                   "New workspace did not complete the tag index upgrade")
        try expect(book.workspaceID != workspace && !book.readOnly && !book.syncing, "Workspace identity/latches")
        try expect(book.entries.isEmpty && book.visible.isEmpty && book.days.isEmpty, "Entries or dates remained")
        try expect(book.unfiled.isEmpty && book.tasks.isEmpty && book.topics.isEmpty &&
                   book.taggedNames.isEmpty && book.frequentTopics.isEmpty, "Stale catalogs")
        try expect(book.activePage == .journal && book.topicOrigin == nil && book.feed == .all, "Navigation was not reset")
        try expect(book.query.isEmpty && book.moodFilter == nil && book.newestFirst && !book.sidebarHidden, "Filters and layout")
        try expect(book.draft.id != oldDraft && book.draft.text.isEmpty && book.draft.mood == nil &&
                   book.draft.day == nil && book.draft.edit == nil, "Stale composer state")
        try expect(book.showSetup && !book.showSettings && !p.bool(forKey: "preparedLibrary.v1"), "Setup should be required")
        try expect(book.editing == nil && !book.focusEditor && book.problem == nil && book.message == nil,
                   "Stale modal or focus state")
        try expect(customSettings.allSatisfy { p.object(forKey: $0) == nil }, "Custom settings retained")
        try expect(p.string(forKey: "journal.folderSync.replicaID") == replica &&
                   p.string(forKey: "unrelated.setting") == "preserve-me", "Reset exceeded its settings scope")
        try expect(!files.fileExists(atPath: local.appending(path: "QuickDraft.json").path), "Quick draft survived")
        try expect(!files.fileExists(atPath: damaged.path), "Damaged draft survived")
        try expect(try Data(contentsOf: other) == Data("non-journal".utf8), "Unrelated Markdown changed")
        let latest = JournalDisk(directory: local)
        try expect(try latest.load().isEmpty, "Journal data or deleted entries survived reset")
        try expect(try latest.loadDraft().text.isEmpty, "Old delayed draft came back")
        let db = local.appending(path: "Journal.sqlite")
        if files.fileExists(atPath: db.path) {
            try expect(try JournalDatabase(url: db).search(old).isEmpty, "Stale SQLite entries")
        }
        let restarted = Notebook(directory: local, preferences: p)
        try await waitForIndex(restarted)
        try expect(restarted.showSetup && restarted.entries.isEmpty && restarted.draft.text.isEmpty, "Restart after reset")
        restarted.finishSetup()
        restarted.draft.text = fresh
        restarted.draft.day = day
        restarted.post()
        try await waitForIndex(restarted)
        try expect(restarted.entries.map(\.text) == [fresh], "Could not rewrite a cleared date")
        let reopened = Notebook(directory: local, preferences: p)
        try await waitForIndex(reopened)
        try expect(!reopened.showSetup && reopened.entries.map(\.text) == [fresh], "Restart after rewrite")
        reopened.query = old
        try await waitForIndex(reopened)
        try expect(reopened.visible.isEmpty, "Old search hit after rewrite")
        reopened.query = fresh
        try await waitForIndex(reopened)
        try expect(reopened.visible.count == 1, "New search failed after reset")
    }

    static func refusals(_ local: URL, outside: URL) async throws {
        let p = prefs()
        let disk = try seed(local)
        let book = Notebook(directory: local, preferences: p)
        try await waitForIndex(book)
        let workspace = book.workspaceID
        let baseline = book.entries
        let page = disk.markdownDirectory.appending(path: day + ".md")
        let bytes = try Data(contentsOf: page)
        book.importing = true
        try await expectRejected(book, "active import")
        book.importing = false
        book.writing = true
        try await expectRejected(book, "writing mode")
        book.writing = false
        book.composingText = true
        try await expectRejected(book, "IME conversion")
        book.composingText = false
        guard let editable = baseline.first(where: { $0.deletedAt == nil }) else {
            throw Failure(description: "Missing live editing fixture")
        }
        book.startEditing(editable)
        try expect(book.editing == editable.id, "Inline editing fixture must be active")
        try await expectRejected(book, "inline editing")
        book.finishEditing()
        let linked = disk.markdownDirectory.appending(path: "2026-01-07.md")
        try files.createSymbolicLink(at: linked, withDestinationURL: outside)
        book.query = old
        try expect(book.searching, "Search should be queued")
        try await expectRejected(book, "a dated symbolic link")
        try await waitForIndex(book)
        try expect(!book.searching, "Search remained busy after validation failed")
        try expect(try Data(contentsOf: page) == bytes, "Failed validation changed the original page")
        try expect(book.workspaceID == workspace && book.entries == baseline && !book.draft.text.isEmpty,
                   "Failed validation lost in-memory state")
        try expect(p.bool(forKey: "preparedLibrary.v1") && p.string(forKey: "appearance") == "dark", "Lost preferences on error")
        try expect(files.fileExists(atPath: local.appending(path: "QuickDraft.json").path), "Lost quick draft on error")
        try expect(try files.destinationOfSymbolicLink(atPath: linked.path) == outside.path, "Unexpected link mutation")
        try files.removeItem(at: linked)
        let restored = Notebook(directory: local, preferences: p)
        try await waitForIndex(restored)
        try expect(restored.entries == baseline && !restored.readOnly, "Repair and restart did not recover the local library")
        try expect(restored.quickPost(text: "still-writable", mood: nil), "Can no longer save after repairing failed reset")
        try await waitForIndex(restored)
    }

    static func corruptDatabase(_ local: URL) async throws {
        let p = prefs()
        p.set(true, forKey: "tagSyntax.v3")
        _ = try seed(local)
        let db = local.appending(path: "Journal.sqlite")
        try Data("broken search cache".utf8).write(to: db)
        let book = Notebook(directory: local, preferences: p)
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while book.indexing && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try expect(!book.indexing && book.entries.count == 3, "Bad cache blocked Markdown loading")
        try await book.resetWorkspace()
        try await waitForIndex(book)
        try expect(book.entries.isEmpty && book.showSetup && !book.readOnly, "Could not reset damaged SQLite")
        try expect(try JournalDatabase(url: db).search(old).isEmpty, "Damaged index was not rebuilt empty")
    }

    static func detachedFolder(_ local: URL, remote: URL) async throws {
        let p = prefs()
        let disk = try seed(local)
        // A plain local fixture is not an iCloud container and is never resolved.
        p.set(SyncMode.folder.rawValue, forKey: "sync.mode")
        p.set(try remote.bookmarkData(options: .minimalBookmark), forKey: "sync.folder")
        p.set(true, forKey: "sync.createdSubfolder")
        p.set(Date(), forKey: "sync.date")
        let book = Notebook(directory: local, preferences: p)
        try expect(book.mode == .folder && book.lastSync != nil, "Fake folder preference not loaded")
        try await book.resetWorkspace()
        try await waitForIndex(book)
        try expect(book.mode == .local && book.lastSync == nil && !book.hasLegacyFolder, "Still in folder mode")
        try expect(preferencesKeys.allSatisfy { p.object(forKey: $0) == nil }, "Folder metadata still present")
        try expect(p.string(forKey: "journal.folderSync.replicaID") == replica, "Replica identity changed")
        try expect(try JournalDisk(directory: disk.directory).load().isEmpty, "Local data retained in folder mode")
        // Simulate an interrupted preferences flush. The detachment marker on
        // disk must override a restored bookmark on the next launch.
        p.set(true, forKey: "preparedLibrary.v1")
        p.set(SyncMode.folder.rawValue, forKey: "sync.mode")
        p.set(Data("orphaned bookmark".utf8), forKey: "sync.folder")
        let restart = Notebook(directory: local, preferences: p)
        try expect(restart.showSetup && restart.mode == .local && p.data(forKey: "sync.folder") == nil,
                   "Folder mode resurrected")
        try await waitForIndex(restart)
    }

    static func references(_ root: URL) async throws {
        let store = prefs()
        let book = Notebook(directory: root, preferences: store)
        let a = JournalEntry(day: day, text: "Café 散步")
        let link = JournalReference.markdown(for: a)
        let b = JournalEntry(day: "2026-01-02", text: "Two links to one target \(link) \(link)")
        let backlink = JournalReference.markdown(for: b)
        try expect(book.commit([b, a]), "Seed reference pair")
        try await waitForIndex(book)
        try expect(book.citations(from: b.id) == [a.id], "Deduplicate repeated links")
        try expect(book.citations(to: a.id) == [b.id], "Resolve inbound links")
        try expect(await book.referenceResults("Café 步", excluding: nil) == [a.id], "Find target via SQLite")
        try expect(await book.referenceResults("2026-01-02", excluding: nil) == [b.id], "Find target by date")
        try expect(await book.referenceResults("", excluding: b.id) == [a.id], "Hide self in inline picker")
        book.draft.text = "My draft"
        book.draft.day = "2026-01-03"
        book.quoteInDraft(a.id)
        try expect(book.draft.text == "My draft\n" + link + "\n" && book.draft.day == "2026-01-03",
                   "Append reference without replacing draft or date")
        book.startEditing(b)
        let before = book.draft
        book.quoteInDraft(a.id)
        try expect(book.draft == before, "Protect unfinished inline edit")
        book.finishEditing()
        try expect(book.change(a.id) { $0.text = "Updated \(link) \(backlink)" }, "Edit target")
        try expect(book.citations(from: a.id) == [b.id] && book.citations(to: b.id) == [a.id],
                   "Allow cycles but ignore self-references")
        try expect(book.change(a.id) { $0.deletedAt = Date() }, "Trash target")
        try expect(book.referenceTarget(a.id) == nil && book.citations(to: b.id).isEmpty,
                   "Hide trashed content and its backlinks")
        try expect(book.citations(from: b.id) == [a.id], "Keep the original ID for a missing target")
        try expect(book.change(a.id) { $0.deletedAt = nil }, "Restore target")
        try await waitForIndex(book)
        try await book.rebuildIndex()
        try await waitForIndex(book)
        try expect(book.citations(to: a.id) == [b.id] && book.referenceTarget(a.id)?.text.hasPrefix("Updated") == true,
                   "Restore linked content after reindexing")
        try await book.resetWorkspace()
        try await waitForIndex(book)
        try expect(book.citations(to: a.id).isEmpty && book.citations(from: b.id).isEmpty &&
                   book.referenceTarget(a.id) == nil, "Disconnect references on reset")
    }

    static func main() async {
        do {
            let root = URL(filePath: files.currentDirectoryPath, directoryHint: .isDirectory)
            try expect(root.lastPathComponent.hasPrefix("scratch-") &&
                       root.deletingLastPathComponent().lastPathComponent == "workspace-check", "Invalid scratch directory")
            let remote = root.appending(path: "simulated-drive/蕉记", directoryHint: .isDirectory)
            try files.createDirectory(at: remote, withIntermediateDirectories: true)
            let external = remote.appending(path: "remote.md")
            let marker = Data("remote fixture".utf8)
            try marker.write(to: external)
            try await staleSearch(root.appending(path: "search"))
            try await references(root.appending(path: "references"))
            try await resetAndRestart(root.appending(path: "local"))
            try await refusals(root.appending(path: "rejection"), outside: external)
            try await corruptDatabase(root.appending(path: "bad-db"))
            try await detachedFolder(root.appending(path: "cloud-local"), remote: remote.deletingLastPathComponent())
            try expect(try Data(contentsOf: external) == marker, "Mock remote changed")
            try expect(try files.contentsOfDirectory(atPath: remote.path) == ["remote.md"], "Mock remote gained files")
            print("Workspace integration: \(checks) checks passed")
        } catch {
            print("Workspace integration failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }
}
