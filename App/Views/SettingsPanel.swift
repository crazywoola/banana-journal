import JournalCore
import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(entries: [JournalEntry]) throws { data = try JournalDisk.encode(entries) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw JournalError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct MarkdownDocument: FileDocument {
    static let type = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static let readableContentTypes = [type]
    var data: Data
    init(entries: [JournalEntry], progress: JournalProgress?) {
        data = JournalEntry.markdownExportData(entries, progress: progress)
    }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw JournalError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct DatabaseDocument: FileDocument {
    static let type = UTType(filenameExtension: "sqlite") ?? .database
    static let readableContentTypes = [type]
    let data: Data
    init(entries: [JournalEntry], progress: JournalProgress?) throws { data = try JournalDatabase.encode(entries, progress: progress) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw JournalError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private enum SelectionKind {
    case logseq, backup, database, history
    var types: [UTType] {
        switch self {
        case .backup: return [.json]
        case .database: return [DatabaseDocument.type, .database]
        case .history: return [UTType(filenameExtension: "bak") ?? .data, .database]
        case .logseq: return [.folder]
        }
    }
}

private struct ImportReview: Sendable {
    let items: [JournalEntry]
    let earlier: [UUID: String]
    let summary: String
    let warnings: [String]
    var transfer: JournalTransfer?

    static func read(_ url: URL, type: SelectionKind, existing: [JournalEntry], progress: JournalProgress?) throws -> Self {
        try SyncAccess.access(url) {
            if type == .history {
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                let old = try JournalDatabase.decode(bytes)
                let recovered = try JournalTransfer.recover(old, existing: existing)
                return ImportReview(items: recovered, earlier: [:],
                                    summary: "可找回 \(recovered.count) 条旧记录。现有版本会保留，已存在的相同内容会跳过。", warnings: [])
            }
            if type == .database {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let incoming = try JournalDatabase.decode(data)
                let merge = try JournalTransfer(existing: existing, incoming: incoming)
                let changed = Set(merge.replacements.map(\.id))
                let earlier = Dictionary(uniqueKeysWithValues: existing.lazy.filter { changed.contains($0.id) }
                    .map { ($0.id, $0.text) })
                var warnings = [String]()
                if merge.conflicts > 0 { warnings.append("有 \(merge.conflicts) 处并发修改。勾选更新后会保留两份正文，否则跳过这些冲突。") }
                return ImportReview(items: merge.additions + merge.replacements, earlier: earlier,
                                    summary: "共 \(incoming.count) 条。可添加 \(merge.additions.count) 条，更新 \(merge.replacements.count) 条。",
                                    warnings: warnings, transfer: merge)
            }
            if type == .backup {
                let data = try JournalDisk.decode(Data(contentsOf: url))
                let ids = Set(existing.map(\.id))
                let items = data.filter { !ids.contains($0.id) }
                return ImportReview(items: items, earlier: [:], summary: "将恢复 \(items.count) 条，跳过 \(data.count - items.count) 条已有记录。", warnings: [])
            }
            let plan = try LogseqImporter.read(folder: url, progress: progress).plan(existing: existing)
            var warnings = plan.issues
            if plan.conflicts > 0 {
                warnings.insert("有 \(plan.conflicts) 条记录在本地和来源中都改过，已保留本地版本。", at: 0)
            }
            let incoming = Set(plan.entries.map(\.id))
            let earlier = Dictionary(uniqueKeysWithValues: existing.lazy
                .filter { incoming.contains($0.id) }.map { ($0.id, $0.text) })
            return ImportReview(items: plan.entries, earlier: earlier,
                                summary: "新增 \(plan.added) 条，更新 \(plan.updated) 条，跳过 \(plan.skipped) 条。",
                                warnings: warnings)
        }
    }
}

struct SettingsPanel: View {
    let importNow: Bool
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    private enum Page: String {
        case reset = "重置工作区"
        case home = "设置", backup = "iCloud 备份", files = "日记与迁移", database = "数据库与搜索"
    }
    @State private var page: Page = .home
    @AppStorage("appearance") private var appearance = JournalAppearance.system
    @State private var showKey = false
    @State private var hasKey = false
    @State private var providerStatus = ""
    @State private var disconnecting = false
    @State private var confirmation = ""
    @FocusState private var confirmingReset: Bool
    @State private var removeKey = false
    @State private var picking = false
    @State private var exporting = false
    @State private var backup: BackupDocument?
    @State private var snapshot: DatabaseDocument?
    @State private var exportingDatabase = false
    @State private var markdown: MarkdownDocument?
    @State private var exportingMarkdown = false
    #if os(macOS)
    @AppStorage("showMenuExtra") private var showMenuExtra = true
    #endif
    @State private var kind = SelectionKind.logseq
    @State private var report: ImportReview?
    @State private var acceptEdits = false
    @State private var busy = false
    @State private var workTitle = ""
    @State private var processed = 0
    @State private var total = 0
    @State private var job = UUID()
    @State private var feedback: String?
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if page != .home && report == nil {
                    ToolButton(icon: JournalIcon.back, label: "返回设置") {
                        feedback = nil
                        errorText = nil
                        confirmation = ""
                        removeKey = false
                        page = .home
                    }.disabled(busy)
                }
                Text(report != nil ? "确认导入" : page.rawValue).font(JournalStyle.TypeStyle.sheetTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()

                ToolButton(icon: JournalIcon.close, label: "关闭") { dismiss() }.disabled(busy)
            }.padding(.horizontal, 22).padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.medium)
            if busy {
                VStack(spacing: JournalStyle.Space.small) {
                    HStack {
                        Text(workTitle)
                        Spacer()
                        if total > 0 { Text("\(processed) / \(total)").monospacedDigit() }
                    }.font(.callout)
                    if total > 0 { ProgressView(value: Double(processed), total: Double(total)) }
                    else { ProgressView().progressViewStyle(.linear) }
                }.padding(.horizontal, JournalStyle.Space.large).padding(.bottom, JournalStyle.Space.medium)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    if let errorText { Text(errorText).foregroundStyle(.red) }
                    if let feedback { Text(feedback).foregroundStyle(Color.leaf) }
                    if let report { review(report) }
                    else {
                        switch page {
                        case .home:
                            home
                        case .reset:
                            resetOptions
                        case .backup:
                            syncOptions
                        case .files:
                            section {
                                #if os(macOS)
                                action("在访达中打开日记", JournalIcon.folder) {
                                    do {
                                        try FileManager.default.createDirectory(at: book.journalFolder, withIntermediateDirectories: true)
                                        if !NSWorkspace.shared.open(book.journalFolder) { errorText = "无法打开日记文件夹。" }
                                    } catch { errorText = error.localizedDescription }
                                }
                                Divider()
                                #else
                                Text("在「文件 → 我的 iPhone 或 iPad → 蕉记 → Journals」打开日记。")
                                #endif
                                action("重新读取 Markdown", JournalIcon.refresh) {
                                    if book.refreshFiles() { feedback = "已读取最新日记。" }
                                    else { errorText = book.problem ?? "请在同步完成后再试。"; book.problem = nil }
                                }.disabled(book.syncing)
                                Divider()
                                action("导出全部为一个 Markdown 文件", JournalIcon.exportFile) {
                                    exportMarkdown()
                                }.disabled(!book.entries.contains(where: { $0.deletedAt == nil }))
                            }
                            Text("每天一份 Markdown。外部编辑时请保留记录之间的注释。").font(.callout)
                            section {
                                action("导出 JSON 备份", JournalIcon.archive) {
                                    prepareBackup()
                                }
                                Divider()
                                action("从 JSON 备份恢复", JournalIcon.history) { pick(.backup) }
                            }.disabled(book.syncing || book.readOnly)
                            Text("JSON 包含回收站，文件未加密。恢复时只添加缺少的记录。").font(.callout)
                        case .database:
                            section { databaseControls }
                        }
                    }
                }
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(4)
                .padding(.horizontal, 22).padding(.bottom, JournalStyle.Space.regular).disabled(busy).journalScrollContent()
            }
            .id(report == nil ? page.rawValue : "确认导入")
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }.sheetSize(480, 560).foregroundStyle(Color.ink).background(Color.canvas)
        .preferredColorScheme(appearance.scheme)
        .interactiveDismissDisabled(busy)
        .sheet(isPresented: $showKey, onDismiss: checkKey) { KeyPanel() }
        .onAppear(perform: checkKey)
        .fileImporter(isPresented: $picking, allowedContentTypes: kind.types) { result in
            do { process(try result.get()) }
            catch { if (error as? CocoaError)?.code != .userCancelled { errorText = error.localizedDescription } }
        }
        .fileExporter(isPresented: $exporting, document: backup, contentType: .json, defaultFilename: "BananaJournal-\(book.today)") { result in
            do { _ = try result.get(); feedback = "备份已导出。" }
            catch { errorText = error.localizedDescription }
            backup = nil
        }
        .fileExporter(isPresented: $exportingMarkdown, document: markdown, contentType: MarkdownDocument.type,
                      defaultFilename: "BananaJournal-\(book.today).md") { result in
            do { _ = try result.get(); feedback = "Markdown 已导出，未包含回收站。" }
            catch { errorText = error.localizedDescription }
            markdown = nil
        }
        .fileExporter(isPresented: $exportingDatabase, document: snapshot, contentType: DatabaseDocument.type,
                      defaultFilename: "BananaJournal-\(book.today).sqlite") { result in
            do { _ = try result.get(); feedback = "已导出 SQLite 数据库。" }
            catch { errorText = error.localizedDescription }
            snapshot = nil
        }
        .confirmationDialog("停止 iCloud 备份？", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("停止同步", role: .destructive) {
                book.disconnect()
            }
        } message: {
            Text("本机和 iCloud 云盘中已有的文件都会保留。")
        }
        .task {
            if importNow {
                try? await Task.sleep(for: .milliseconds(320))
                if !Task.isCancelled { pick(.logseq) }
            }
        }
        .onDisappear { if !busy { book.importing = false } }
    }

    @ViewBuilder private var home: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            groupTitle("外观")
            HStack(spacing: JournalStyle.Space.medium) {
                ForEach(JournalAppearance.allCases, id: \.self) { option in
                    AppearanceChoice(option: option, selection: $appearance)
                }
            }
        }
        settingsGroup("应用") {
            settingRow("iCloud 备份", JournalIcon.cloud,
                       detail: book.mode == .local ? "未开启" : (book.syncIssue == nil ? "已开启" : "需检查"),
                       warning: book.syncIssue != nil) { page = .backup }
            rowDivider
            settingRow("关联洞察", JournalIcon.insights, detail: providerStatus) { showKey = true }
            #if os(macOS)
            rowDivider
            Toggle(isOn: $showMenuExtra) {
                rowLabel("菜单栏快速记录", JournalIcon.compose)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.rowHeight)
            #endif
        }
        settingsGroup("数据管理") {
            settingRow("导入 Logseq 日记", JournalIcon.importFile) { pick(.logseq) }
                .disabled(book.syncing || book.readOnly)
            rowDivider
            settingRow("日记与迁移", JournalIcon.folder) { page = .files }
            rowDivider
            settingRow("数据库与搜索", JournalIcon.database) { page = .database }
        }
        settingRow("重置工作区", JournalIcon.reset, destructive: true) {
            confirmation = ""
            removeKey = false
            feedback = nil
            errorText = nil
            page = .reset
        }
        .padding(.horizontal, JournalStyle.Space.small)
        .accessibilityIdentifier("workspace.reset")
    }

    private func groupTitle(_ title: String) -> some View {
        Text(verbatim: title).font(JournalStyle.TypeStyle.label)
            .foregroundStyle(Color.quiet).accessibilityAddTraits(.isHeader)
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            groupTitle(title)
            VStack(spacing: 0) { rows() }
                .padding(.horizontal, JournalStyle.Space.small)
                .padding(.vertical, JournalStyle.Space.tight)
                .paperSurface(radius: JournalStyle.Radius.button)
        }
    }

    private var rowDivider: some View {
        Color.hairline.opacity(0.75).frame(height: 1).padding(.leading, 38).padding(.trailing, JournalStyle.Space.small)
    }

    private func rowLabel(_ title: String, _ icon: String, destructive: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 20)
                .foregroundStyle(destructive ? Color.destructive : .leaf)
            Text(verbatim: title).font(JournalStyle.TypeStyle.body)
                .foregroundStyle(destructive ? Color.destructive : .ink)
        }
    }

    private func settingRow(_ title: String, _ icon: String, detail: String = "",
                            warning: Bool = false, destructive: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: JournalStyle.Space.small) {
                rowLabel(title, icon, destructive: destructive).layoutPriority(1)
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(JournalStyle.TypeStyle.caption)
                        .foregroundStyle(warning ? Color.caution : .quiet)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Image(systemName: JournalIcon.forward).font(JournalStyle.menuChevron).foregroundStyle(Color.hint)
            }
            .frame(minHeight: JournalStyle.rowHeight)
            .padding(.horizontal, JournalStyle.Space.small).contentShape(Rectangle())
        }
        .buttonStyle(.plain).journalHover(destructive ? .destructive.opacity(0.06) : .panel)
        .accessibilityLabel(title).accessibilityValue(detail)
    }

    @ViewBuilder private var resetOptions: some View {
        let trashed = book.entries.lazy.filter { $0.deletedAt != nil }.count
        section {
            Label(book.readOnly ? "无法核对本机记录数量" :
                    "本机 \(book.entries.count - trashed) 条记录，回收站 \(trashed) 条",
                  systemImage: JournalIcon.trash)
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.ink)
            Text("永久清除本机日记、草稿、标签、双链、SQLite 和索引，恢复默认设置并返回首次引导。此操作无法撤销。")
            if !book.entries.isEmpty && !book.readOnly {
                Button { prepareBackup() } label: {
                    Label("先导出 JSON 备份", systemImage: JournalIcon.exportFile)
                }.buttonStyle(.plain).foregroundStyle(Color.leaf)
                Text("备份包含回收站，不含草稿，文件未加密。").font(.caption)
            }
        }
        Label {
            Text("将断开 iCloud。云端备份和其他设备保持原样，重新连接同一文件夹会导回旧记录。")
        } icon: {
            Image(systemName: JournalIcon.cloud).foregroundStyle(Color.leaf)
        }
        if hasKey {
            Toggle("同时移除本机所有 AI 密钥", isOn: $removeKey)
                .toggleStyle(.switch).controlSize(.small)
        }
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text("输入 RESET 确认清空本机工作区").foregroundStyle(Color.ink)
                .font(JournalStyle.TypeStyle.action)
            TextField("RESET", text: $confirmation, prompt: Text("RESET").foregroundColor(.hint))
                .accessibilityIdentifier("workspace.confirmation")
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                .keyboardType(.asciiCapable)
                #endif
                .focused($confirmingReset)
                .journalField(focused: confirmingReset)
                .onChange(of: book.libraryRevision) { confirmation = "" }
            if !book.canResetWorkspace && !busy {
                Text("请等同步、导入或编辑结束后再重置。").font(.caption)
            }
        }
        Button(role: .destructive, action: reset) {
            Label("清空并重置", systemImage: JournalIcon.trash)
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.borderedProminent).tint(.red)
        .accessibilityIdentifier("workspace.erase")
        .disabled(confirmation != "RESET" || !book.canResetWorkspace)
    }

    private func reset() {
        guard confirmation == "RESET", book.canResetWorkspace, !busy else { return }
        confirmation = ""
        _ = begin("正在重置本机工作区…")
        Task { [removeKey] in
            defer { busy = false }
            do { try await book.resetWorkspace() }
            catch {
                errorText = "未完成重置。\(error.localizedDescription)"
                return
            }
            if removeKey {
                do { try InsightKey.removeAll() }
                catch { book.problem = "工作区已重置，仍有密钥未能移除。请在「设置 → 关联洞察」重试。" }
            }
        }
    }

    @ViewBuilder private var databaseControls: some View {
        if book.indexing {
            HStack { ProgressView().controlSize(.small); Text("正在建立全文索引…") }
        } else if book.indexIssue {
            Text("索引不可用，当前直接检索正文。请尝试重建索引。").foregroundStyle(.orange)
        } else if !book.readOnly {
            Text("已索引 \(book.entries.count) 条记录，包含回收站。修改 Markdown 后可在此重新建立全文索引。")
        }
        action("重建索引", JournalIcon.rebuild) {
            _ = begin("正在核对本地 Markdown…")
            Task {
                defer { busy = false }
                do { try await book.rebuildIndex() }
                catch { errorText = error.localizedDescription }
            }
        }.disabled(book.indexing || book.syncing || book.readOnly)
        Divider()
        Text("SQLite 文件包含正文、回收站和同步信息，未加密。可在其他设备导入，并与已有日记合并。")
        action("导出 SQLite 数据库", JournalIcon.databaseExport) {
            let progress = begin("正在生成 SQLite 快照…")
            Task { [entries = book.entries] in
                do {
                    snapshot = try await Task.detached { try DatabaseDocument(entries: entries, progress: progress.report) }.value
                    exportingDatabase = true
                } catch { errorText = error.localizedDescription }
                busy = false
            }
        }.disabled(book.readOnly)
        action("导入 SQLite 数据库", JournalIcon.databaseImport) { pick(.database) }
            .disabled(book.syncing || book.readOnly)
    }

    private func checkKey() {
        let provider = InsightPreferences.load(in: book.insightDefaults).provider
        let active = try? InsightKey.isConfigured(provider)
        providerStatus = provider.rawValue + (active == true ? " · 已配置" : active == false ? "" : " · 需解锁")
        // Keep removal available even if the keychain is temporarily locked.
        hasKey = InsightProvider.allCases.contains { (try? InsightKey.isConfigured($0)) != false }
    }

    @ViewBuilder private var syncOptions: some View {
        section {
            Label("Markdown 与 SQLite", systemImage: JournalIcon.cloudBackup)
                .font(.headline).foregroundStyle(Color.ink)
            Text("在 Mac 和 iPhone 上选择同一个私人 iCloud 云盘文件夹。保存后自动备份每日文件，并合并两端的记录。")
            if book.mode != .local { Text("明文数据库含回收站。密钥和草稿只留在本机。").font(.callout) }
        }
        if book.mode == .local {
            CloudFolderPicker()
        } else {
            if book.syncing { Label("正在合并日记…", systemImage: JournalIcon.rebuild) }
            else if let issue = book.syncIssue { Text(issue).foregroundStyle(.orange) }
            else if let last = book.lastSync { Text("上次写入  " + last.formatted(date: .abbreviated, time: .shortened)) }
            HStack {
                Button("立即同步") { book.sync() }.buttonStyle(JournalButton())
                Spacer()
                Button("停止同步", role: .destructive) { disconnecting = true }.buttonStyle(.plain)
            }.disabled(book.syncing)
        }
        Divider()
        action("从 BAK 找回旧版本", JournalIcon.history) { pick(.history) }
            .disabled(book.readOnly || book.syncing)
        Text("选择 Backups 中的 .bak 文件。恢复时保留现有记录。").font(.caption)
    }

    private func review(_ value: ImportReview) -> some View {
        let additions = value.items.filter { value.earlier[$0.id] == nil }
        let selected = value.transfer?.selected(includeUpdates: acceptEdits) ?? (acceptEdits ? value.items : additions)
        return LazyVStack(alignment: .leading, spacing: 14) {
            Text(value.summary).font(.headline).foregroundStyle(Color.ink)
            if !value.earlier.isEmpty {
                Toggle("同时更新已有记录", isOn: $acceptEdits)
                    .foregroundStyle(Color.ink)
                Text(kind == .database ? "将按记录编号合并。请核对正文和回收站状态，关闭此选项可只导入新增记录。" : "同名笔记库或同一天的块顺序变化可能影响匹配。请核对下方原文与来源，关闭此选项可只导入新增记录。")
            }
            if !value.warnings.isEmpty {
                Text(value.warnings.prefix(8).joined(separator: "\n")).foregroundStyle(.orange)
                if value.warnings.count > 8 { Text("还有 \(value.warnings.count - 8) 个问题。") }
            }
            HStack {
                Button("返回") { book.importing = false; report = nil }.buttonStyle(JournalButton(primary: false))
                Spacer()
                Button("确认导入") {
                    let progress = begin("正在写入日记…")
                    Task {
                        defer { busy = false }
                        do {
                            try await book.merge(selected, progress: progress.report)
                            book.showSettings = false
                            book.importing = false
                            book.message = "已导入 \(selected.count) 条记录"
                            dismiss()
                        } catch { errorText = error.localizedDescription }
                    }
                }.buttonStyle(JournalButton()).disabled(selected.isEmpty)
            }
            ForEach(value.items.filter { value.earlier[$0.id] != nil }) { item in
                Divider()
                Text(item.day + (item.deletedAt == nil ? " · 更新" : " · 移至回收站")).font(.caption)
                Text("原文").font(.caption.bold())
                Text(verbatim: value.earlier[item.id] ?? "")
                Text("来源").font(.caption.bold()).foregroundStyle(Color.leaf)
                Text(verbatim: item.text).foregroundStyle(Color.ink)
            }
            ForEach(value.transfer?.conflictCopies ?? []) { item in
                Divider()
                Text(item.day + " · 同时保留的副本" + (item.deletedAt == nil ? "" : " · 回收站")).font(.caption)
                Text(verbatim: item.text)
            }
            if additions.count > 25 { Text("仅预览前 25 条新增记录。").font(.caption) }
            ForEach(additions.prefix(25)) { item in
                Divider()
                Text(item.day + (item.deletedAt == nil ? "" : " · 回收站")).font(.caption)
                Text(verbatim: String(item.text.prefix(160))).foregroundStyle(Color.ink).lineLimit(3)
            }
        }
    }

    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13).padding(.horizontal, JournalStyle.Space.regular)
            .paperSurface(radius: JournalStyle.Radius.card)
    }

    private func action(_ label: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        settingRow(label, icon, action: action)
            .padding(.horizontal, -JournalStyle.Space.small)
    }

    private struct Operation: Sendable {
        let report: JournalProgress
    }

    private func begin(_ title: String) -> Operation {
        let id = UUID()
        job = id
        processed = 0
        total = 0
        workTitle = title
        busy = true
        errorText = nil
        feedback = nil
        return Operation { completed, count in
            Task { @MainActor in
                guard id == job, busy, completed >= processed else { return }
                processed = completed
                total = count
            }
        }
    }

    private func prepareBackup() {
        _ = begin("正在生成备份…")
        Task { [entries = book.entries] in
            defer { busy = false }
            do {
                backup = try await Task.detached { try BackupDocument(entries: entries) }.value
                exporting = true
            } catch { errorText = error.localizedDescription }
        }
    }

    private func exportMarkdown() {
        let progress = begin("正在导出 Markdown…")
        Task { [entries = book.entries] in
            markdown = await Task.detached(priority: .userInitiated) {
                MarkdownDocument(entries: entries, progress: progress.report)
            }.value
            busy = false
            exportingMarkdown = true
        }
    }

    private func pick(_ value: SelectionKind) {
        kind = value
        acceptEdits = false
        feedback = nil
        errorText = nil
        picking = true
    }

    private func process(_ url: URL) {
        guard !book.syncing else { errorText = "请在同步结束后再试。"; return }
        book.importing = true
        let progress = begin("正在读取并核对记录…")
        let values = book.entries
        let choice = kind
        Task {
            do {
                report = try await Task.detached(priority: .userInitiated) {
                    try ImportReview.read(url, type: choice, existing: values, progress: progress.report)
                }.value
            } catch {
                book.importing = false
                errorText = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Previews use the actual journal palette. Splitting the same geometry in
/// two keeps the system preview readable under either host appearance.
private struct AppearanceChoice: View {
    let option: JournalAppearance
    @Binding var selection: JournalAppearance
    @State private var hovering = false
    private var selected: Bool { option == selection }

    var body: some View {
        Button { selection = option } label: {
            VStack(spacing: 6) {
                ZStack {
                    preview.environment(\.colorScheme, option.scheme ?? .light)
                    if option == .system {
                        preview.environment(\.colorScheme, .dark)
                            .mask {
                                GeometryReader { frame in
                                    Rectangle().frame(width: frame.size.width / 2)
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool).strokeBorder(Color.hairline))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.button)
                    .strokeBorder(selected ? Color.leaf : hovering ? .hint : .clear, lineWidth: selected ? 2 : 1))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: JournalIcon.success).font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.palette).foregroundStyle(Color.onPine, Color.pine)
                            .background(Color.paper, in: Circle()).padding(7)
                    }
                }
                .accessibilityHidden(true)
                Text(option.title).font(JournalStyle.TypeStyle.label)
                    .foregroundStyle(selected ? Color.leaf : .ink)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(option.title).accessibilityIdentifier("appearance.\(option.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var preview: some View {
        Canvas { context, size in
            let w = size.width
            func shape(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                       _ color: Color, radius: CGFloat = 1.5) {
                let rect = CGRect(x: x * w, y: y, width: width * w, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
            }
            shape(0, 0, 1, size.height, .canvas, radius: 0)
            shape(0, 0, 0.27, size.height, .panel, radius: 0)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.055, y: 8, width: 7, height: 7)), with: .color(.honey))
            shape(0.035, 21, 0.2, 8, .selection, radius: 3)
            shape(0.065, 24, 0.12, 2, .leaf)
            shape(0.065, 35, 0.14, 2, .quiet.opacity(0.4))
            shape(0.065, 44, 0.1, 2, .quiet.opacity(0.4))
            shape(0.34, 9, 0.28, 4, .ink.opacity(0.86))
            shape(0.34, 20, 0.59, 20, .paper, radius: 4)
            shape(0.39, 25, 0.32, 2, .hint.opacity(0.45))
            shape(0.76, 32, 0.12, 4, .honey, radius: 2)
            shape(0.34, 47, 0.53, 2, .quiet.opacity(0.45))
            shape(0.34, 54, 0.38, 2, .quiet.opacity(0.30))
        }
    }
}
