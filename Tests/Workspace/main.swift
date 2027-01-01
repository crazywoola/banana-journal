import Foundation
import JournalCore
import SwiftUI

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
    static let customSettings = ["appearance", "writingSize", "writingSerif", "calendarOpen", "topicsOpen", "sidebarWidth", "showMenuExtra"]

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
        p.set(320, forKey: "sidebarWidth")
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
    static func sourceRelease() throws {
        func release(_ path: String, status: Int = 200) -> SourceRelease? {
            let url = URL(string: "https://github.com/" + path)!
            return SourceRelease(response: HTTPURLResponse(url: url, statusCode: status,
                                                           httpVersion: nil, headerFields: nil)!)
        }
        let tag = "crazywoola/banana-journal/releases/tag/v"
        let latest = release(tag + "1.10.0")
        try expect(latest?.isNewer(than: "1.9.9") == true, "Compare release components numerically")
        try expect(latest?.isNewer(than: "1.10.0") == false, "Current version needs no update")
        try expect(latest?.isNewer(than: "2.0.0") == false, "Do not recommend a downgrade")
        try expect(latest?.source.absoluteString == "https://github.com/crazywoola/banana-journal/tree/v1.10.0",
                   "An iPhone user gets source for the exact version, never a Mac installer")
        try expect(release(tag + "1.2.3", status: 404) == nil, "HTTP failures are not version results")
        try expect(release("unrelated/banana-journal/releases/tag/v9.9.9") == nil, "Ignore unrelated redirects")
        for suffix in ["", "1.2", "beta", "1.2.3-rc.1", "1.2.3?next=elsewhere", "1.2.3/other"] {
            try expect(release(tag + suffix) == nil, "Only accept stable release tags")
        }
    }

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

    static func subpageNavigation(_ root: URL) async throws {
        let book = Notebook(directory: root, preferences: prefs())
        let entry = JournalEntry(day: day, text: "Morning walk #park", mood: "😌", isStarred: true)
        try expect(book.commit([entry], publish: false), "Seed a journal for navigation")
        book.select(.starred)
        book.query = "walk"
        book.newestFirst = false
        book.moodFilter = "😌"
        book.draft.text = "Still writing"
        book.draftVisible = true
        book.openPage(.topics)
        try expect(book.returnTitle == "星标记录", "Identify the collection that opened tag management")
        book.openGraph(for: "park")
        let session = book.graphSession
        try expect(book.graphCenter == "park" && book.returnTitle == "标签管理", "Graph is centered on the selected tag")
        book.select(.topic("park"), retainingSource: true)
        try expect(book.topicOrigin == .graph && book.visible.map(\.id) == [entry.id], "Show unfiltered graph sources")
        book.startEditing(entry)
        book.goBack()
        book.openGraph(for: "other")
        try expect(book.activePage == .journal && book.graphCenter == "park", "Navigation cannot abandon an edit")
        book.finishEditing()
        book.goBack()
        try expect(book.activePage == .graph && book.graphSession == session, "Graph traversal survives opening records")
        book.goBack()
        try expect(book.activePage == .topics, "Graph must return to tag details before leaving the browser")
        book.goBack()
        try await waitForIndex(book)
        try expect(book.activePage == .journal && book.feed == .starred && book.query == "walk" &&
                   book.moodFilter == "😌" && !book.newestFirst && book.visible.map(\.id) == [entry.id],
                   "Returning to the original collection must restore filters, sort and results")
        try expect(book.draftVisible && book.draft.text == "Still writing", "Preserve the existing draft")
        book.openPage(.discovery)
        book.discoveryPosition = 2
        book.select(.day(day), retainingSource: true)
        try expect(book.returnTitle == "发现", "A date opened from Discovery remembers its source")
        book.goBack()
        try expect(book.activePage == .discovery && book.discoveryPosition == 2, "Keep the group after a day visit")
        book.openPage(.roam)
        book.almanacDay = day
        book.select(.day(day), retainingSource: true)
        try expect(book.returnTitle == "漫游" && book.fromRoam, "Keep the route back to the almanac")
        book.goBack()
        try expect(book.activePage == .roam && book.almanacDay == day, "Reopen the selected day")
        book.openPage(.todos)
        book.goBack()
        try expect(book.feed == .starred && book.activePage == .journal, "Sidebar workspaces are peers")
        book.select(.topic("park"), retainingSource: true)
        book.openGraph(for: "other")
        try expect(book.graphSession != session, "Opening a different external topic starts a new graph trail")
        book.select(.trash)
        book.goBack()
        try expect(book.activePage == .journal && book.feed == .all && book.query.isEmpty,
                   "Selecting a collection directly must not leave hidden routes")
        book.flushDraft()
        try await waitForIndex(book)
    }

    static func editWhileSearching(_ root: URL) async throws {
        let book = Notebook(directory: root, preferences: prefs())
        let a = JournalEntry(day: day, text: "apple")
        let b = JournalEntry(day: day, text: "banana")
        try expect(book.commit([a, b], publish: false), "Seed searchable entries")
        book.query = a.text
        try await waitForIndex(book)
        try expect(book.visible.map(\.id) == [a.id], "First search shows the editable row")
        book.query = b.text
        book.startEditing(a)
        try await waitForIndex(book)
        try expect(book.editing == a.id && Set(book.visible.map(\.id)) == [a.id, b.id],
                   "A pending result must not remove the active editor and its controls")
        book.finishEditing()
        try expect(book.visible.map(\.id) == [b.id] && book.query == b.text,
                   "Closing the editor restores the current results")
    }

    static func todoRoundTrip(_ root: URL) async throws {
        let book = Notebook(directory: root, preferences: prefs())
        let source = JournalEntry(day: day, text: "## Work #study\n- [ ] First\n- [x] Done\n- [ ] Second")
        let trash = JournalEntry(day: day, text: "- [ ] Not here", deletedAt: Date())
        try expect(book.commit([source, trash], publish: false), "Seed checklist")
        book.draft.text = "Keep this draft"
        book.openPage(.todos)
        try expect(book.openTodos.map(\.todo.text) == ["First", "Second"], "List individual pending tasks only")
        let second = book.openTodos[1]
        book.scheduleTodo(second, day: "2027-02-01", time: "09:30")
        try expect(book.openTodos[1].todo.time == "09:30", "Timed task in catalog")
        book.completeTodo(second)
        try expect(book.openTodos.count == 2, "A stale selection cannot overwrite another change")
        book.completeTodo(book.openTodos[0])
        try expect(book.openTodos.count == 1 && book.openTodos.first?.entryID == source.id, "Only first box completed")
        try expect(book.referenceTarget(source.id)?.text.contains("- [x] First\n- [x] Done") == true, "Changed the source")
        try expect(book.activePage == .todos && book.draft.text == "Keep this draft", "Leave page and draft intact")
        try await waitForIndex(book)
        let reopened = Notebook(directory: root, preferences: prefs())
        try expect(reopened.openTodos.first?.todo.day == "2027-02-01", "Persist schedule on disk")
        guard let remaining = reopened.openTodos.first else { throw Failure(description: "Lost scheduled task") }
        reopened.scheduleTodo(remaining, day: nil, time: nil)
        try expect(reopened.openTodos.first?.todo.day == nil && reopened.openTodos.first?.todo.text == "Second",
                   "Clear schedule without changing task text")
        try expect(reopened.change(source.id) { $0.deletedAt = Date() } && reopened.openTodos.isEmpty, "Trash removes tasks")
        try expect(reopened.change(source.id) { $0.deletedAt = nil } && reopened.openTodos.count == 1, "Restore reindexes")
        try expect(reopened.change(source.id) { $0.text = "A\n- [ ] Send\nB\n- [ ] Send" }, "Two identical tasks")
        let editingA = reopened.openTodos[0]
        try expect(reopened.change(source.id) { $0.text = "B\n- [ ] Send" }, "B takes over the same line")
        reopened.scheduleTodo(editingA, day: "2027-02-03", time: nil)
        reopened.completeTodo(editingA)
        try expect(reopened.referenceTarget(source.id)?.text == "B\n- [ ] Send",
                   "An open picker or checkbox cannot update an identical task after the source changed")
        try await waitForIndex(reopened)
    }

    static func frequentTopics(_ root: URL) async throws {
        let book = Notebook(directory: root, preferences: prefs())
        let names = (1...11).map { "沿着城市里的旧河道散步时记下的植物和鸟类观察手册 第\(String(format: "%02d", $0))册" }
        let notes = names.map { JournalEntry(day: day, text: "[[\($0)]]") }
        try expect(book.commit(notes, publish: false), "Seed long topic titles")
        try expect(book.frequentTopics == names, "Keep every long title, including distinct suffixes")
        book.select(.topic(names[10]))
        try expect(book.visible.map(\.id) == [notes[10].id], "The eleventh topic selects its own entry")

        let additional = (1...40).map { "#series\($0)" }.joined(separator: " ")
        let popular = JournalEntry(day: day, text: "[[\(names[10])]] [[\(names[10])]] " + additional)
        let trash = JournalEntry(day: day, text: "#excluded", deletedAt: Date())
        try expect(book.commit(notes + [popular, trash], publish: false), "Seed additional topics")
        try expect(book.frequentTopics.first == names[10] && book.topics[names[10]] == 2,
                   "Rank by number of records, not repeated mentions")
        try expect(book.frequentTopics.count == 51 && Set(book.frequentTopics) == Set(book.topics.keys),
                   "Keep all pages of live tags and links without duplicates")
        try expect(!book.frequentTopics.contains("excluded"), "Omit deleted topics")
        try await waitForIndex(book)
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
        try expect(book.entries.count == 3 && !book.openTodos.isEmpty && !book.unfiled.isEmpty && !book.topics.isEmpty,
                   "Synthetic fixture did not populate the catalog")
        let workspace = book.workspaceID
        let oldDraft = book.draft.id
        book.openPage(.graph)
        book.almanacDay = day
        book.memoryDeck = try MemoryDeck(entries: book.entries, today: book.today)
        try Data("[]".utf8).write(to: book.collectionURL)
        book.graphCenter = "测试"
        book.discoveryPosition = 2
        book.select(.topic("测试"), retainingSource: true)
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
        try expect(book.unfiled.isEmpty && book.openTodos.isEmpty && book.topics.isEmpty &&
                   book.taggedNames.isEmpty && book.frequentTopics.isEmpty, "Stale catalogs")
        try expect(book.activePage == .journal && book.topicOrigin == nil && book.feed == .all, "Navigation was not reset")
        try expect(book.almanacDay == nil && book.memoryDeck == nil && !files.fileExists(atPath: book.collectionURL.path), "Clear Roam state and saved filters")
        try expect(book.graphCenter == nil && book.discoveryPosition == 0 && book.returnTitle == "全部", "Clear subpage history")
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

    static func folderSelection(_ local: URL, parent: URL) async throws {
        let store = prefs()
        _ = try seed(local)
        let book = Notebook(directory: local, preferences: store)
        let before = book.entries
        let library = parent.appending(path: "蕉记", directoryHint: .isDirectory)
        let database = library.appending(path: "Database", directoryHint: .isDirectory)
        try files.createDirectory(at: database, withIntermediateDirectories: true)
        let snapshot = database.appending(path: "journal-" + replica + ".sqlite")
        try Data("local test fixture".utf8).write(to: snapshot)
        let initial = try files.subpathsOfDirectory(atPath: parent.path).sorted()
        var visited = [URL]()
        try SyncAccess.requireCloudDrive(parent, useChild: true) { url in
            visited.append(url)
            return url == database
        }
        try expect(visited == [parent, library, database], "Cloud metadata lookup escaped the selected root")
        for (url, create) in [(parent, false), (library, false), (parent, true)] {
            do {
                try await book.useFolder(url, create: create)
                throw Failure(description: "A local folder passed as iCloud Drive")
            } catch SyncAccess.LocationError.outsideDrive {}
            try expect(!book.syncing && book.mode == .local && book.entries == before, "Failed choice affected the journal")
            try expect(preferencesKeys.allSatisfy { store.object(forKey: $0) == nil }, "Saved a rejected bookmark")
        }
        try expect(try files.subpathsOfDirectory(atPath: parent.path).sorted() == initial, "Selection wrote to a local folder")
        try await waitForIndex(book)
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

    static func insightCopies(_ root: URL) async throws {
        let preferences = prefs()
        let book = Notebook(directory: root, preferences: preferences)
        let image = root.appending(path: "trail.png")
        try png.write(to: image)
        let photo = try JournalMedia.importFile(image, into: book.mediaFolder)
        let long = JournalEntry(day: day, text: String(repeating: "林间小路一直向北。\n", count: 500) + "终点",
                                mood: "😌", media: [photo], isStarred: true)
        let a = JournalEntry(day: "2026-01-02", text: "Café [[Garden]] #seeds")
        let b = JournalEntry(day: "2026-01-03", text: "Morning walk [[Garden]] #seeds")
        try expect(book.commit([b, a, long]), "Seed insight sources")
        book.draft.text = "Unfinished thought"
        book.draft.day = "2026-01-04"
        book.draft.mood = "😌"
        book.flushDraft()
        let draft = book.draft

        let result = "## 林间散步\n\n- 一路向北"
        try book.checkInsightSources([long])
        try book.saveInsightCopy("  " + result + "\n", sources: [long])
        try book.saveInsightCopy("Planting together", sources: [a, b])
        try expect(book.entries.count == 5 && book.draft == draft, "Save two separate copies without consuming the draft")
        try await waitForIndex(book)

        let next = Notebook(directory: root, preferences: preferences)
        try await waitForIndex(next)
        guard let organized = next.entries.first(where: { $0.text.hasPrefix(result) }),
              let graph = next.entries.first(where: { $0.text.hasPrefix("Planting together") }) else {
            throw Failure(description: "Missing insight copies after relaunch")
        }
        try expect(organized.text == result + "\n\n原文  " + JournalReference.markdown(for: long) &&
                   next.citations(from: organized.id) == [long.id], "Organized copy must link to the exact original")
        try expect(next.citations(from: graph.id) == [a.id, b.id] && next.citations(to: a.id) == [graph.id] &&
                   next.citations(to: b.id) == [graph.id], "Graph copy links to both selected sources in review order")
        try expect(next.referenceTarget(long.id) == long && next.referenceTarget(a.id) == a &&
                   next.referenceTarget(b.id) == b && next.draft == draft, "Source records and draft must survive relaunch")
        try expect(try Data(contentsOf: photo.url(in: next.mediaFolder)) == png &&
                   organized.media.isEmpty && graph.media.isEmpty, "Preserve original media without copying it to AI results")

        func reject(_ sources: [JournalEntry]) throws {
            do {
                try next.saveInsightCopy("Stale result", sources: sources)
                throw Failure(description: "Saved a result for invalid sources")
            } catch InsightReviewError.changed {}
            do {
                try next.checkInsightSources(sources)
                throw Failure(description: "Approved a request for invalid sources")
            } catch InsightReviewError.changed {}
        }
        do {
            try next.saveInsightCopy(" \n\t", sources: [long])
            throw Failure(description: "Saved an empty result containing only a backlink")
        } catch InsightReviewError.unavailable {}
        try reject([])
        // Canonically equivalent strings compare equal in Swift, but these are
        // different bytes from those reviewed. Change the actual Markdown on disk.
        let page = next.journalFolder.appending(path: a.day + ".md")
        let raw = try String(contentsOf: page, encoding: .utf8)
        let external = raw.decomposedStringWithCanonicalMapping
        try expect(raw == external && !raw.utf8.elementsEqual(external.utf8), "Fixture must exercise a Unicode change")
        try external.write(to: page, atomically: true, encoding: .utf8)
        try reject([b, a])
        try expect(try Data(contentsOf: page) == Data(external.utf8), "Revalidation overwrote an external edit")
        try expect(next.change(long.id) { $0.deletedAt = Date() }, "Trash a reviewed long record")
        try reject([long])
        try await waitForIndex(next)
        let disk = JournalDisk(directory: root)
        try expect(try disk.load().count == 5 && disk.loadDraft() == draft, "Rejected results changed the journal or draft")
    }

    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")!

    static func mediaRoundTrip(_ root: URL) async throws {
        let preferences = prefs()
        let book = Notebook(directory: root, preferences: preferences)
        let source = root.deletingLastPathComponent().appending(path: "sample.png")
        try png.write(to: source)
        let photo = try JournalMedia.importFile(source, into: book.mediaFolder)
        book.markUnpublished([photo])
        book.draft.media = [photo]
        book.draft.day = day
        book.mediaImports = 1
        book.post()
        try expect(book.entries.isEmpty && !book.canResetWorkspace, "In-flight import must block save and reset")
        book.mediaImports = 0
        book.flushDraft()
        try expect(try JournalDisk(directory: root).loadDraft().media == [photo], "Persist media-only draft")
        book.post()
        try await waitForIndex(book)
        try expect(book.entries.first?.media == [photo] && book.draft.media.isEmpty, "Save without body text")
        let saved = book.entries[0]
        try expect(saved.day == day && saved.text.isEmpty, "Media-only entry keeps chosen date")
        let original = photo.url(in: book.mediaFolder)
        let markdown = try String(contentsOf: book.journalFolder.appending(path: day + ".md"), encoding: .utf8)
        try expect(markdown.contains("../Media/" + photo.filename), "Portable relative media path")
        book.startEditing(saved)
        let second = try JournalMedia.importFile(source, into: book.mediaFolder)
        book.markUnpublished([second])
        book.draft.edit?.media = [second]
        book.discardUnpublished(photo)
        book.finishEditing()
        try expect(try Data(contentsOf: original) == png, "Cancel must retain published original")
        try expect(!files.fileExists(atPath: second.url(in: book.mediaFolder).path), "Cancel cleans new copy")
        book.startEditing(saved)
        book.draft.edit?.media = []
        book.flushDraft()
        let reopened = Notebook(directory: root, preferences: preferences)
        try expect(reopened.editing == saved.id && reopened.draft.edit?.media.isEmpty == true, "Recover a media-only edit")
        reopened.finishEditing()
        try expect(reopened.quickPost(text: "", mood: nil, media: [photo]), "Quick capture accepts photo only")
        try await waitForIndex(reopened)
        try expect(reopened.entries.count == 2 && reopened.entries.allSatisfy { $0.media == [photo] }, "Both entries keep their original")
    }

    static func draftMediaRecovery(_ root: URL) async throws {
        let preferences = prefs()
        let book = Notebook(directory: root, preferences: preferences)
        let source = root.appending(path: "source.mp4")
        let bytes = Data([0, 0, 0, 16]) + Data("ftypmp42".utf8) + Data(repeating: 0, count: 2_000_000)
        try bytes.write(to: source)
        func video() throws -> JournalMedia { try JournalMedia.importFile(source, into: book.mediaFolder) }
        func exists(_ item: JournalMedia) -> Bool { files.fileExists(atPath: item.url(in: book.mediaFolder).path) }
        struct MenuDraft: Encodable { let text = ""; let media: [JournalMedia] }
        func saveMenu(_ media: [JournalMedia]) throws {
            try JSONEncoder().encode(MenuDraft(media: media)).write(to: book.quickDraftURL, options: .atomic)
        }
        let main = try video(), edit = try video(), menu = try video(), shared = try video()
        let replaced = try video(), history = try video(), unknown = try video()
        let entry = JournalEntry(day: day, text: "Existing")
        try expect(book.commit([entry]), "Seed note for restored inline edit")
        let unsaved = try video()
        book.markUnpublished([unsaved])
        book.draft.day = day
        book.draft.media = [unsaved]
        let page = book.journalFolder.appending(path: day + ".md")
        let content = try Data(contentsOf: page)
        try (content + Data("\nExternal revision".utf8)).write(to: page)
        book.post()
        try expect(book.draft.media == [unsaved] && book.entries.count == 1, "External edit rejects conflicting save")
        try content.write(to: page)
        book.draft.media = []
        book.discardUnpublished(unsaved)
        try expect(!exists(unsaved), "Failed save must not revoke cleanup rights")
        book.markUnpublished([main, edit, menu, shared, replaced, history])
        book.draft.media = [main, shared, replaced, history, unknown]
        try saveMenu([menu, shared])
        book.startEditing(entry)
        book.draft.edit?.media = [edit]
        book.flushDraft()
        try await waitForIndex(book)

        let next = Notebook(directory: root, preferences: preferences)
        next.finishEditing()
        try expect(!exists(edit) && exists(main), "Cancel restored inline edit without touching new-entry draft")
        next.discardUnpublished(main)
        try expect(exists(main), "A current draft keeps its original")
        next.draft.media.removeAll { $0 == main || $0 == shared }
        next.discardUnpublished(main)
        next.discardUnpublished(shared)
        try expect(!exists(main) && exists(shared), "Clean restored video but protect the menu bar draft")
        next.quickDraftMedia = [shared]
        try saveMenu([])
        next.discardUnpublished(shared)
        try expect(exists(shared), "Protect unsaved menu bar references")
        next.quickDraftMedia = []
        next.discardUnpublished(shared)
        next.discardUnpublished(menu)
        try expect(!exists(shared) && !exists(menu), "Removing the last draft reference reclaims each video")
        try expect(next.change(entry.id) { $0.media = [history]; $0.deletedAt = Date() }, "Publish in Trash")
        try expect(next.change(entry.id) { $0.media = [] }, "Unlink historical original")
        next.flushDraft()
        try await waitForIndex(next)

        let replacement = replaced.url(in: next.mediaFolder)
        try bytes.write(to: replacement, options: .atomic)
        try FolderSync.markManagedMedia(replaced, in: next.mediaFolder)
        let last = Notebook(directory: root, preferences: preferences)
        last.draft.media = []
        [replaced, history, unknown].forEach(last.discardUnpublished)
        try expect(exists(replaced) && exists(history) && exists(unknown), "Protect replacement, history and unregistered files")
        try expect(try Data(contentsOf: source) == bytes, "Never modify the input file")
        try await waitForIndex(last)
        try await last.resetWorkspace()
        try expect(!files.fileExists(atPath: root.appending(path: "DraftMedia.json").path), "Reset draft media registrations")
        try await waitForIndex(last)
    }

    // Reproduce the full four-topic review with macOS set to always show scrollbars.
    // Render into an offscreen window and measure the primary button's actual insets.
    static func reviewLayout(_ root: URL) async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let now = Date()
        let prior = CalendarDay.calendar.date(byAdding: .day, value: -1, to: now)!
        let entries = (0..<18).map { i in
            JournalEntry(day: CalendarDay.key(i < 15 ? now : prior),
                         text: "[[Topic \(i % 4)]]" + (i == 0 ? "\n- [ ] Read" : ""))
        }
        try JournalDisk(directory: root).save(entries)
        let book = Notebook(directory: root, preferences: prefs())
        try expect(WeekReview(entries: book.entries, now: now).topics.count == 4, "Four review topics")
        let host = NSHostingView(rootView: ReviewPanel().environment(book).environment(\.colorScheme, .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while host.fittingSize.height < 400 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        func hasScroll(_ view: NSView) -> Bool {
            view is NSScrollView || view.subviews.contains(where: hasScroll)
        }
        try expect(!hasScroll(host), "The weekly review must fit without scrolling")
        try expect((400...535).contains(host.bounds.height), "Full review fits the minimum Mac window")
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw Failure(description: "Unable to render weekly review")
        }
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / host.bounds.width
        func filled(right: CGFloat, bottom: CGFloat) -> Bool {
            let x = image.pixelsWide - 1 - Int(right * scale)
            let y = image.pixelsHigh - 1 - Int(bottom * scale)
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.alphaComponent > 0.9 && color.greenComponent > color.redComponent + 0.1
        }
        let inset = JournalStyle.sheetInset
        try expect(!filled(right: inset + 20, bottom: inset - 2) && filled(right: inset + 20, bottom: inset + 2),
                   "Weekly review action has a bottom margin")
        try expect(!filled(right: inset - 2, bottom: inset + 18) && filled(right: inset + 2, bottom: inset + 18),
                   "Weekly review action has a trailing margin")
        try await waitForIndex(book)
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
            try sourceRelease()
            try await staleSearch(root.appending(path: "search"))
            try await subpageNavigation(root.appending(path: "navigation"))
            try await editWhileSearching(root.appending(path: "editing-search"))
            try await todoRoundTrip(root.appending(path: "todo-topics"))
            try await frequentTopics(root.appending(path: "frequent-topics"))
            try await mediaRoundTrip(root.appending(path: "media-workspace"))
            try await draftMediaRecovery(root.appending(path: "draft-media"))
            try await references(root.appending(path: "references"))
            try await insightCopies(root.appending(path: "insight-copies"))
            try await resetAndRestart(root.appending(path: "local"))
            try await refusals(root.appending(path: "rejection"), outside: external)
            try await corruptDatabase(root.appending(path: "bad-db"))
            try await folderSelection(root.appending(path: "picker-local"), parent: root.appending(path: "picker-parent", directoryHint: .isDirectory))
            try await detachedFolder(root.appending(path: "cloud-local"), remote: remote.deletingLastPathComponent())
            try await reviewLayout(root.appending(path: "weekly-review"))
            try expect(try Data(contentsOf: external) == marker, "Mock remote changed")
            try expect(try files.contentsOfDirectory(atPath: remote.path) == ["remote.md"], "Mock remote gained files")
            print("Workspace integration: \(checks) checks passed")
        } catch {
            print("Workspace integration failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }
}
