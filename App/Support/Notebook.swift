import SwiftUI
import JournalCore

enum JournalPage: String {
    case journal = "日记", topics = "标签管理", todos = "待办事项", graph = "知识图谱", discovery = "发现", roam = "漫游"
}

enum Feed: Equatable {
    case all, starred, unfiled, trash, day(String), topic(String)

    var title: String {
        switch self {
        case .all: "全部记录"
        case .starred: "星标记录"
        case .unfiled: "待整理"
        case .trash: "回收站"
        case .day: "当日记录"
        case let .topic(name): name
        }
    }

    var day: String? {
        if case .day(let key) = self { return key }
        return nil
    }
}

@Observable @MainActor
final class Notebook {
    private let disk: JournalDisk
    private let search: SearchLibrary
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var queryTask: Task<Void, Never>?
    private(set) var indexing = false
    private(set) var indexIssue = false
    private(set) var searching = false
    private var matches = Set<UUID>()
    var journalFolder: URL { disk.markdownDirectory }
    var mediaFolder: URL { disk.mediaDirectory }
    var collectionURL: URL { disk.directory.appendingPathComponent("SavedCollections.json") }
    var mediaImports = 0
    var quickDraftURL: URL { disk.quickDraft }
    @ObservationIgnored var quickDraftMedia = Set<JournalMedia>()
    @ObservationIgnored private var unpublished = Set<JournalMedia>()

    func markUnpublished(_ items: [JournalMedia]) {
        guard !items.isEmpty, !readOnly, !resettingWorkspace else { return }
        let candidates = Set(items)
        guard entries.allSatisfy({ candidates.isDisjoint(with: $0.media) }) else { return }
        do {
            try disk.registerDraftMedia(items)
            unpublished.formUnion(items)
        } catch { message = "附件已保留。无法登记临时文件，移除后原件将留在本机。" }
    }

    func discardUnpublished(_ item: JournalMedia) {
        guard unpublished.contains(item), !readOnly, !resettingWorkspace, !savingBatch,
              !draft.media.contains(item), draft.edit?.media.contains(item) != true, !quickDraftMedia.contains(item),
              !entries.contains(where: { $0.media.contains(item) }) else { return }
        flushDraft()
        guard pendingDraft == nil, draftWritable else { return }
        do {
            if try disk.discardDraftMedia(item) { unpublished.remove(item) }
        }
        catch { message = "已移除附件，但未能清理本机临时文件。" }
    }

    private func protectPublishedMedia(_ values: [JournalEntry]) {
        guard !unpublished.isEmpty else { return }
        let used = unpublished.intersection(values.lazy.flatMap(\.media))
        guard !used.isEmpty else { return }
        do {
            try disk.publishDraftMedia(used)
            unpublished.subtract(used)
        } catch {
            unpublished.removeAll()
            message = "草稿附件状态不可用，已保留本机原件。"
        }
    }

    private(set) var unfiled = Set<UUID>()
    struct OpenTodo: Identifiable, Hashable, Sendable {
        struct ID: Hashable, Sendable {
            let entryID: UUID
            let line: Int
        }

        let entryID: UUID
        let entryDay: String
        let sourceRevision: UUID
        let todo: JournalTodo
        var id: ID { ID(entryID: entryID, line: todo.line) }
    }

    private(set) var openTodos = [OpenTodo]()
    var showWeek = false
    private(set) var entries: [JournalEntry] = []
    private(set) var days = Set<String>()
    private(set) var topics = [String: Int]()
    private struct References: Sendable {
        let tags: Set<String>
        let all: Set<String>
        let cited: [UUID]
        let todos: [JournalTodo]
        // Shared by the tasks parsed from this exact version of the text.
        let sourceRevision = UUID()

        init(_ entry: JournalEntry) {
            todos = JournalTodo.open(in: entry.text)
            tags = Set(entry.tags)
            all = tags.union(entry.topics)
            cited = JournalReference.targets(in: entry.text).filter { $0 != entry.id }
        }
    }

    private var topicsByEntry = [UUID: References]()
    private var positions = [UUID: Int]()
    private var backlinks = [UUID: [UUID]]()
    private(set) var taggedNames = Set<String>()
    private(set) var readOnly = false
    var problem: String?
    var message: String?
    private(set) var libraryRevision = 0
    private(set) var activePage = JournalPage.journal
    // Only navigation state lives here. A return always uses the current catalog,
    // so edits, removals and sync changes are reflected even after a round trip.
    private struct Location {
        let page: JournalPage
        let feed: Feed
        let query: String
        let mood: String?
        let newestFirst: Bool
        let draftVisible: Bool
    }
    private var path = [Location]()
    var graphCenter: String?
    private(set) var graphSession = UUID()
    var discoveryPosition = 0
    var almanacDay: String?
    var memoryDeck: MemoryDeck?
    var fromRoam: Bool { path.last?.page == .roam }
    var draftVisible = false

    var topicOrigin: JournalPage? {
        guard activePage == .journal, case .topic = feed else { return nil }
        return path.last?.page
    }

    var returnTitle: String {
        guard let origin = path.last else { return activePage == .journal ? "全部" : "日记" }
        if origin.page != .journal { return origin.page.rawValue }
        switch origin.feed {
        case .all: return origin.query.isEmpty && origin.mood == nil ? "日记" : "筛选结果"
        case .topic: return "主题记录"
        default: return origin.feed.title
        }
    }

    private func rememberLocation() {
        if path.count == 32 { path.removeFirst() }
        path.append(Location(page: activePage, feed: feed, query: query, mood: moodFilter,
                             newestFirst: newestFirst, draftVisible: draftVisible))
    }

    func goBack() {
        guard canNavigate else { return }
        guard let previous = path.popLast() else { select(.all); return }
        activePage = previous.page
        feed = previous.feed
        moodFilter = previous.mood
        query = previous.query
        newestFirst = previous.newestFirst
        draftVisible = previous.draftVisible
        focusEditor = false
        showSidebar = false
        showSearch = false
        jump += 1
    }
    var canNavigate: Bool {
        editing == nil && !writing && !composingText && !showSetup && !showWeek &&
        !savingBatch && !importing && !showSettings && mediaImports == 0
    }

    // Sidebar destinations are peers. Following a link inside a page instead
    // pushes its source, including the filters that produced the current results.
    func openPage(_ page: JournalPage) {
        guard canNavigate else { return }
        if page != activePage {
            if activePage == .journal {
                if path.last?.page == page { goBack(); return }
                rememberLocation()
                if page == .graph, case .topic(let name) = feed { centerGraph(on: name) }
            } else {
                while let previous = path.last, previous.page != .journal { path.removeLast() }
                if page == .journal { _ = path.popLast() }
            }
        }
        focusEditor = false
        showSearch = false
        showSidebar = false
        activePage = page
    }

    private func centerGraph(on name: String) {
        guard graphCenter != name else { return }
        graphCenter = name
        graphSession = UUID()
    }

    func openGraph(for name: String) {
        guard canNavigate else { return }
        if activePage != .graph {
            if path.last?.page == .graph {
                goBack()
            } else {
                rememberLocation()
                activePage = .graph
                focusEditor = false
                showSearch = false
                showSidebar = false
            }
        }
        centerGraph(on: name)
    }

    var feed = Feed.all
    var query = "" {
        didSet { if oldValue != query { runSearch() } }
    }
    var moodFilter: String?
    var newestFirst = true
    private(set) var editing: UUID?
    var focusEditor = false
    var writing = false
    var composingText = false
    var canFocusWrite: Bool {
        !readOnly && !composingText && !showSettings && !showWeek && activePage == .journal &&
        !showSidebar && !showSetup && !importing && mediaImports == 0 && feed != .trash
    }

    func toggleWriting() {
        guard canFocusWrite else { return }
        showSearch = false
        writing.toggle()
        if editing == nil {
            draftVisible = true
            focusEditor = true
        }
        flushDraft()
    }
    var showSettings = false
    var showSetup = false
    private(set) var hasLegacyFolder = false
    private(set) var savingBatch = false
    private(set) var frequentTopics: [String] = []
    private static let setupKey = "preparedLibrary.v1"
    private static let tagVersionKey = "tagSyntax.v3"
    private(set) var workspaceID = UUID()
    private(set) var resettingWorkspace = false
    func finishSetup() {
        do {
            try disk.allowWorkspaceConnection()
            prefs.set(true, forKey: Self.setupKey)
            showSetup = false
        } catch { problem = "无法完成初始化，请检查日记目录的访问权限。" }
    }
    var showSearch = false
    var activated = false
    var showSidebar = false
    var sidebarHidden = false
    var jump = 0
    var today = CalendarDay.key(Date())
    private let drafts = DispatchQueue(label: "journal.drafts", qos: .utility)
    @ObservationIgnored private var pendingDraft: DispatchWorkItem?
    @ObservationIgnored private var draftWritable = true
    var draft = JournalDraft() {
        didSet {
            guard draftWritable, !readOnly, !resettingWorkspace, oldValue != draft else { return }
            pendingDraft?.cancel()
            let work = DispatchWorkItem { [disk, draft, weak self] in
                do { try disk.saveDraft(draft) }
                catch { Task { @MainActor in self?.problem = "草稿未能保存，请检查可用空间。" } }
            }
            pendingDraft = work
            drafts.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    private(set) var mode: SyncMode = .local
    private(set) var syncing = false
    private(set) var lastSync: Date?
    private(set) var syncIssue: String?
    var importing = false
    private var syncAgain = false
    private var syncTask: Task<Void, Never>?
    private let prefs: UserDefaults
    var insightDefaults: UserDefaults { prefs }
    private static let syncModeKey = "sync.mode"
    private static let bookmarkKey = "sync.folder"
    private static let childKey = "sync.createdSubfolder"
    private static let syncDateKey = "sync.date"

    init(directory: URL? = nil, preferences: UserDefaults = .standard) {
        var root = directory ?? URL.applicationSupportDirectory.appendingPathComponent("BananaJournal", isDirectory: true)
        var settings = preferences
        #if os(iOS)
        var markdown: URL? = directory == nil ? URL.documentsDirectory.appendingPathComponent("Journals", isDirectory: true) : nil
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if let run = ProcessInfo.processInfo.environment["JOURNAL_TEST_RUN"].flatMap(UUID.init) {
            root = URL.temporaryDirectory.appendingPathComponent(run.uuidString)
            // Each run has its own preferences as well as its own files. A relaunch
            // of the same run must exercise the real persisted setup/reset state.
            settings = UserDefaults(suiteName: "journal.tests." + run.uuidString)!
            if settings.object(forKey: Self.setupKey) == nil {
                settings.set(ProcessInfo.processInfo.environment["JOURNAL_TEST_WELCOME"] != "1",
                             forKey: Self.setupKey)
            }
            markdown = nil
        }
        #endif
        prefs = settings
        #if os(iOS)
        disk = JournalDisk(directory: root, markdownDirectory: markdown)
        #else
        disk = JournalDisk(directory: root)
        #endif
        search = SearchLibrary(directory: root)
        // If the process exited before preferences were flushed, the on-disk
        // marker still bars the previous iCloud bookmark from repopulating the library.
        if disk.isDetached { Self.forgetWorkspace(in: prefs) }
        let savedMode = prefs.string(forKey: Self.syncModeKey)
        // Legacy bookmarks may refer to a generic drive. Let the owner opt
        // in to the new readable Markdown backup before the first write.
        hasLegacyFolder = savedMode == "云盘文件夹" && prefs.data(forKey: Self.bookmarkKey) != nil
        mode = savedMode.flatMap(SyncMode.init) ?? .local
        if mode == .folder { lastSync = prefs.object(forKey: Self.syncDateKey) as? Date }
        showSetup = mode == .local && !prefs.bool(forKey: Self.setupKey)
        if mode == .folder { prefs.set(true, forKey: Self.setupKey) }
        do {
            let values = try disk.load()
            do { unpublished = try disk.unpublishedMedia() }
            catch { message = "草稿附件状态不可用，已保留本机原件。" }
            index(values)
        }
        catch {
            readOnly = true
            showSetup = false
            problem = "无法读取本地日记。已暂停写入和同步，原文件未被覆盖。\n\(error.localizedDescription)"
            return
        }
        do {
            var saved = try disk.loadDraft()
            // A crash between saving a new entry and clearing its draft must not duplicate it.
            if entries.contains(where: { $0.id == saved.id }) { saved = JournalDraft() }
            if let edit = saved.edit {
                if let original = entries.first(where: { $0.id == edit.id && $0.deletedAt == nil }),
                   original.text != edit.text || original.mood != edit.mood || original.media != edit.media {
                    feed = .day(original.day)
                    editing = edit.id
                    message = "已恢复上次未保存的修改"
                } else {
                    saved.edit = nil
                }
            }
            draft = saved
        } catch {
            do {
                try disk.preserveBrokenDraft()
                problem = "草稿无法读取，已保留损坏的草稿文件。已保存的日记不受影响。"
            } catch {
                draftWritable = false
                problem = "草稿文件暂时无法访问，请手动保存记录。本次不会覆盖旧草稿。"
            }
        }
    }

    func flushDraft() {
        guard let pendingDraft, draftWritable, !readOnly, !resettingWorkspace else { return }
        pendingDraft.cancel()
        let snapshot = draft
        do {
            try drafts.sync { try disk.saveDraft(snapshot) }
            self.pendingDraft = nil
        }
        catch { problem = "草稿未能保存，请检查可用空间。" }
    }

    func completeTodo(_ item: OpenTodo) {
        updateTodo(item) { JournalTodo.completing(in: $0, line: item.todo.line) }
    }

    func scheduleTodo(_ item: OpenTodo, day: String?, time: String?) {
        updateTodo(item) { JournalTodo.scheduling(in: $0, line: item.todo.line, day: day, time: time) }
    }

    private func updateTodo(_ item: OpenTodo, transform: (String) -> String) {
        // A date picker may have stayed open through an iCloud refresh. Never
        // toggle a different checkbox that has moved onto the original line.
        guard canNavigate, !readOnly, !syncing, let entry = referenceTarget(item.entryID),
              let links = topicsByEntry[item.entryID], links.sourceRevision == item.sourceRevision,
              links.todos.contains(item.todo) else {
            message = "暂时无法修改这条待办，请重新选择。"
            return
        }
        let text = transform(entry.text)
        guard text != entry.text else { return }
        change(entry.id) { $0.text = text }
    }

    func startEditing(_ entry: JournalEntry) {
        guard editing == nil, entry.deletedAt == nil, mediaImports == 0 else { return }
        focusEditor = false
        draft.edit = entry
        editing = entry.id
    }

    func finishEditing() {
        guard mediaImports == 0 else { return }
        let pending = draft.edit?.media ?? []
        writing = false
        draft.edit = nil
        editing = nil
        flushDraft()
        pending.forEach(discardUnpublished)
    }

    private struct Catalog: Sendable {
        let entries: [JournalEntry]
        var days = Set<String>()
        var openTodos = [OpenTodo]()
        var unfiled = Set<UUID>()
        var lookup = [UUID: References]()
        var positions = [UUID: Int]()
        var backlinks = [UUID: [UUID]]()
        var taggedNames = Set<String>()
        var topics = [String: Int]()
        var frequent = [String]()

        init(_ values: [JournalEntry], previous: [UUID: String] = [:],
             linksByID: [UUID: References] = [:]) {
            entries = values.sorted(by: JournalEntry.newestFirst)
            for (position, entry) in entries.enumerated() where entry.deletedAt == nil {
                positions[entry.id] = position
                days.insert(entry.day)
                let links: References
                if let cached = linksByID[entry.id], previous[entry.id] == entry.text {
                    links = cached
                } else {
                    links = References(entry)
                }
                for todo in links.todos {
                    openTodos.append(OpenTodo(entryID: entry.id, entryDay: entry.day,
                                              sourceRevision: links.sourceRevision, todo: todo))
                }
                if links.all.isEmpty { unfiled.insert(entry.id) }
                taggedNames.formUnion(links.tags)
                lookup[entry.id] = links
                for target in links.cited { backlinks[target, default: []].append(entry.id) }
                for name in links.all { topics[name, default: 0] += 1 }
            }
            // The sidebar reveals this ranking in batches as the user requests more.
            frequent = topics.sorted { a, b in
                a.value == b.value ? a.key < b.key : a.value > b.value
            }.map(\.key)
        }
    }

    private func index(_ values: [JournalEntry]) {
        let previous = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.text) })
        install(Catalog(values, previous: previous, linksByID: topicsByEntry))
    }

    private func install(_ catalog: Catalog, rebuild: Bool = false) {
        // Only a successful save or load withdraws draft ownership. Startup
        // repeats this check if a crash separated the commit and the withdrawal.
        protectPublishedMedia(catalog.entries)
        libraryRevision += 1
        entries = catalog.entries
        openTodos = catalog.openTodos
        days = catalog.days
        unfiled = catalog.unfiled
        topicsByEntry = catalog.lookup
        positions = catalog.positions
        backlinks = catalog.backlinks
        taggedNames = catalog.taggedNames
        topics = catalog.topics
        frequentTopics = catalog.frequent
        let upgrade = !prefs.bool(forKey: Self.tagVersionKey)
        updateIndex(force: rebuild || upgrade)
    }

    func rebuildIndex() async throws {
        guard !readOnly, !syncing, !importing, !savingBatch, editing == nil else {
            throw TagLibrary.ChangeError.stale
        }
        savingBatch = true
        defer { savingBatch = false }
        let catalog = try await Task.detached(priority: .userInitiated) { [disk] in
            try Catalog(disk.load())
        }.value
        install(catalog, rebuild: true)
    }

    private func updateIndex(force: Bool = false) {
        revision += 1
        let version = revision
        indexing = true
        Task { [entries] in
            do {
                try await search.update(entries, revision: version, force: force)
                guard version == revision else { return }
                indexIssue = false
                prefs.set(true, forKey: Self.tagVersionKey)
                prefs.removeObject(forKey: "tagSyntax.v2")
            } catch {
                guard version == revision else { return }
                indexIssue = true
            }
            indexing = false
            runSearch()
        }
    }

    private func runSearch() {
        queryTask?.cancel()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { searching = false; matches = []; return }
        searching = true
        queryTask = Task { [entries, revision] in
            do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
            let found = await search.results(for: term, revision: revision, entries: entries)
            guard !Task.isCancelled else { return }
            matches = found
            searching = false
        }
    }

    var visible: [JournalEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = entries.filter { entry in
            guard (entry.deletedAt != nil) == (feed == .trash) else { return false }
            // A search started just before the pencil was tapped can finish
            // during editing. Keep Save and Cancel reachable until it closes.
            if entry.id == editing { return true }
            if let moodFilter, moodFilter != entry.mood { return false }
            switch feed {
            case .starred: if !entry.isStarred { return false }
            case .unfiled: if !unfiled.contains(entry.id) { return false }
            case .day(let key): if key != entry.day { return false }
            case .topic(let name): if topicsByEntry[entry.id]?.all.contains(name) != true { return false }
            default: break
            }
            return term.isEmpty || matches.contains(entry.id)
        }
        return newestFirst ? filtered : filtered.reversed()
    }

    func select(_ next: Feed, retainingSource: Bool = false) {
        guard mediaImports == 0 else { message = "正在添加图片或视频，请稍候"; return }
        guard editing == nil else { message = "请先保存或取消正在编辑的记录"; return }
        if retainingSource && (activePage != .journal || next != feed || !query.isEmpty || moodFilter != nil) {
            rememberLocation()
        } else if !retainingSource {
            path.removeAll()
        }
        activePage = .journal
        feed = next
        focusEditor = false
        draftVisible = false
        query = ""
        moodFilter = nil
        showWeek = false
        showSidebar = false
        showSearch = false
        jump += 1
    }

    func compose() {
        guard editing == nil else { return }
        select(.all)
        focusEditor = true
    }

    func referenceTarget(_ id: UUID) -> JournalEntry? {
        guard let position = positions[id], entries.indices.contains(position),
              entries[position].id == id, entries[position].deletedAt == nil else { return nil }
        return entries[position]
    }

    func hasTopic(_ name: String, in id: UUID) -> Bool { topicsByEntry[id]?.all.contains(name) == true }

    func citations(from id: UUID) -> [UUID] { topicsByEntry[id]?.cited ?? [] }

    func citations(to id: UUID) -> [UUID] {
        positions[id] == nil ? [] : backlinks[id] ?? []
    }

    /// Use the same SQLite index as global search without disturbing feed filters.
    /// Return only IDs so that a deleted entry cannot linger in the picker.
    func referenceResults(_ query: String, excluding excluded: UUID?) async -> [UUID] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? nil : await search.results(for: term, revision: revision, entries: entries)
        guard !Task.isCancelled else { return [] }
        return entries.compactMap { item in
            guard item.id != excluded, item.deletedAt == nil else { return nil }
            if let matches, !matches.contains(item.id), !item.day.contains(term) { return nil }
            return item.id
        }
    }

    func quoteInDraft(_ id: UUID) {
        guard canNavigate, !readOnly, let target = referenceTarget(id) else { return }
        var next = draft
        if next.day == nil { next.day = feed.day ?? today }
        if !next.text.isEmpty && next.text.last?.isNewline != true { next.text += "\n" }
        next.text += JournalReference.markdown(for: target) + "\n"
        draft = next
        draftVisible = true
        jump += 1
        focusEditor = true
    }

    @discardableResult
    func commit(_ values: [JournalEntry], publish: Bool = true) -> Bool {
        guard !readOnly, !savingBatch else { return false }
        do {
            try disk.save(values)
            index(values)
            if publish { scheduleSync() }
            return true
        } catch {
            problem = "记录未能保存。\(error.localizedDescription)"
            return false
        }
    }

    func quickPost(text: String, mood: String?, media: [JournalMedia] = []) -> Bool {
        guard mediaImports == 0, !media.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !importing, !readOnly, editing == nil else { return false }
        let now = Date()
        return commit([JournalEntry(day: CalendarDay.key(now), createdAt: now, modifiedAt: now,
                                    text: text, mood: mood, media: media)] + entries)
    }

    @discardableResult
    func refreshFiles() -> Bool {
        guard !syncing, !importing, !savingBatch, editing == nil, !readOnly else { return false }
        do {
            let current = try disk.load().sorted(by: JournalEntry.newestFirst)
            if entries != current { index(current) }
            return true
        } catch {
            problem = "外部日记文件暂时无法读取。\(error.localizedDescription)"
            return false
        }
    }

    func post() {
        guard editing == nil, mediaImports == 0,
              !draft.media.isEmpty || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let date = Date()
        let target = draft.day ?? feed.day ?? CalendarDay.key(date)
        let entry = JournalEntry(id: draft.id, day: target, createdAt: date, modifiedAt: date,
                                 text: draft.text, mood: draft.mood, media: draft.media)
        guard commit([entry] + entries) else { return }
        writing = false
        draft = JournalDraft()
        flushDraft()
        newestFirst = true
        select(target == CalendarDay.key(date) ? .all : .day(target))
        #if os(iOS)
        focusEditor = false
        #endif
    }

    @discardableResult
    func change(_ id: UUID, _ edit: (inout JournalEntry) -> Void) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        var copy = entries
        edit(&copy[index])
        copy[index].modifiedAt = Date()
        return commit(copy)
    }

    /// Keep bulk imports and tag changes out of the editing thread. The disk
    /// transaction verifies external Markdown changes before it writes any page.
    func applyBatch(_ values: [JournalEntry], replacing base: [JournalEntry],
                    progress: JournalProgress? = nil, rebuild: Bool = true) async throws {
        guard !readOnly, !savingBatch, !syncing, editing == nil, base == entries else {
            throw TagLibrary.ChangeError.stale
        }
        savingBatch = true
        defer { savingBatch = false }
        let catalog = try await Task.detached(priority: .userInitiated) { [disk] in
            try disk.save(values, progress: progress)
            return Catalog(values)
        }.value
        install(catalog, rebuild: rebuild)
        scheduleSync()
    }

    func merge(_ items: [JournalEntry], progress: JournalProgress?) async throws {
        let ids = Set(items.map(\.id))
        try await applyBatch(entries.filter { !ids.contains($0.id) } + items, replacing: entries,
                             progress: progress, rebuild: false)
        select(.all)
    }

    var canResetWorkspace: Bool {
        !resettingWorkspace && !savingBatch && !syncing && !importing &&
        !writing && !composingText && editing == nil && mediaImports == 0
    }

    private static func forgetWorkspace(in preferences: UserDefaults) {
        // Retain unrelated preferences, the installation's replica ID and Keychain items.
        InsightPreferences.reset(in: preferences)
        for key in [syncModeKey, bookmarkKey, childKey, syncDateKey, tagVersionKey, "tagSyntax.v2",
                    "appearance", "writingSize", "writingSerif", "showMenuExtra",
                    "calendarOpen", "topicsOpen", "sidebarWidth"] {
            preferences.removeObject(forKey: key)
        }
        preferences.set(false, forKey: setupKey)
    }

    func resetWorkspace() async throws {
        guard canResetWorkspace else { throw TagLibrary.ChangeError.stale }
        resettingWorkspace = true
        savingBatch = true
        defer {
            resettingWorkspace = false
            savingBatch = false
            // On a rejected reset the old feed may still be on screen, even
            // when the disk is read-only and reindexing cannot resume it.
            if searching { runSearch() }
        }

        syncTask?.cancel()
        syncTask = nil
        syncAgain = false
        queryTask?.cancel()
        pendingDraft?.cancel()
        pendingDraft = nil
        // A cancelled work item might already be writing. Drain the queue before
        // handing the files to the reset transaction and invalidate old index tasks.
        await withCheckedContinuation { continuation in
            drafts.async { continuation.resume() }
        }
        revision += 1
        await search.close(through: revision)
        indexing = false
        let wasDetached = disk.isDetached
        do {
            try await Task.detached(priority: .userInitiated) { [disk] in
                try disk.detachWorkspace()
                try disk.resetWorkspace()
            }.value
        } catch WorkspaceResetError.recoveryPending {
            readOnly = true
            disconnect()
            throw WorkspaceResetError.recoveryPending
        } catch {
            if !wasDetached {
                do { try disk.allowWorkspaceConnection() }
                catch { disconnect() }
            }
            // Resume only if the original documents are still intact.
            if !readOnly {
                do {
                    let restored = try disk.load()
                    index(restored)
                    if draftWritable { try disk.saveDraft(draft) }
                } catch {
                    readOnly = true
                    disconnect()
                }
            }
            throw error
        }

        Self.forgetWorkspace(in: prefs)
        unpublished.removeAll()
        quickDraftMedia.removeAll()
        mode = .local
        hasLegacyFolder = false
        lastSync = nil
        syncIssue = nil
        readOnly = false
        draftWritable = true
        draft = JournalDraft()
        focusEditor = false
        sidebarHidden = false
        newestFirst = true
        graphCenter = nil
        graphSession = UUID()
        discoveryPosition = 0
        almanacDay = nil
        memoryDeck = nil
        message = nil
        problem = nil
        indexIssue = false
        select(.all)
        install(Catalog([]), rebuild: true)
        showSettings = false
        showSetup = true
        workspaceID = UUID()
    }

    func useFolder(_ url: URL, create: Bool) async throws {
        guard !syncing, !readOnly, !resettingWorkspace, mode == .local else { throw CancellationError() }
        syncing = true
        let connection: (bookmark: Data, useChild: Bool)
        do {
            defer { syncing = false }
            connection = try await Task.detached(priority: .userInitiated) {
                do {
                    return try SyncAccess.connect(url, create: create)
                } catch {
                    // Files can return an empty first listing while materializing metadata.
                    // Only retry a read-only connection, never a creation.
                    guard !create else { throw error }
                    try await Task.sleep(for: .milliseconds(350))
                    return try SyncAccess.connect(url, create: false)
                }
            }.value
        }
        try Task.checkCancellation()
        guard mode == .local, !readOnly, !resettingWorkspace else { throw CancellationError() }
        try disk.allowWorkspaceConnection()
        prefs.set(connection.bookmark, forKey: Self.bookmarkKey)
        prefs.set(connection.useChild, forKey: Self.childKey)
        setMode(.folder)
    }

    func reuseFolder() throws {
        guard hasLegacyFolder, let previous = prefs.data(forKey: Self.bookmarkKey)
        else { throw SyncAccess.LocationError.outsideDrive }
        let validated = try SyncAccess.validatedBookmark(previous)
        prefs.set(validated, forKey: Self.bookmarkKey)
        prefs.removeObject(forKey: Self.childKey)
        setMode(.folder)
    }

    func disconnect() {
        prefs.removeObject(forKey: Self.bookmarkKey)
        prefs.removeObject(forKey: Self.childKey)
        setMode(.local)
    }

    func backupAccess() -> (bookmark: Data, useChild: Bool)? {
        guard mode == .folder, let data = prefs.data(forKey: Self.bookmarkKey) else { return nil }
        return (data, prefs.bool(forKey: Self.childKey))
    }

    private func setMode(_ newMode: SyncMode) {
        mode = newMode
        hasLegacyFolder = false
        prefs.set(mode.rawValue, forKey: Self.syncModeKey)
        prefs.removeObject(forKey: Self.syncDateKey)
        syncIssue = nil
        lastSync = nil
        sync()
    }

    private func scheduleSync() {
        guard mode != .local else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.sync()
        }
    }

    func sync() {
        guard !readOnly, mode != .local, !importing, !savingBatch, editing == nil else { return }
        guard !syncing else { syncAgain = true; return }
        let base = entries
        let originals = mediaFolder
        let bookmark = prefs.data(forKey: Self.bookmarkKey)
        let useChild = prefs.bool(forKey: Self.childKey)
        syncing = true
        Task {
            defer {
                syncing = false
                if syncAgain {
                    syncAgain = false
                    scheduleSync()
                }
            }
            do {
                let (result, refreshed) = try await Task.detached(priority: .utility) { () -> (FolderSyncResult, Data?) in
                    guard let bookmark else { throw CocoaError(.fileReadNoPermission) }
                    return try SyncAccess.exchange(base, bookmark: bookmark, useChild: useChild, mediaDirectory: originals)
                }.value
                if let refreshed { prefs.set(refreshed, forKey: Self.bookmarkKey) }
                // Don't move an item under the insertion point while the user is typing.
                while editing != nil { try await Task.sleep(for: .milliseconds(350)) }
                let final = try FolderSync.reconcile(result, base: base, current: entries)
                if base != entries { syncAgain = true }
                if entries != final.entries && !commit(final.entries, publish: false) {
                    syncIssue = "未能保存同步内容"; return
                }
                if final.conflicts > 0 { message = "已保留 \(final.conflicts) 条冲突记录的副本" }
                syncIssue = nil
                lastSync = Date()
                prefs.set(lastSync, forKey: Self.syncDateKey)
            } catch {
                syncIssue = (error as? LocalizedError)?.errorDescription ?? "同步失败，请检查网络或重新选择文件夹。"
            }
        }
    }
}
