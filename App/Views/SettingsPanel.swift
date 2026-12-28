import CoreTransferable
import JournalCore
import SwiftUI
import UniformTypeIdentifiers

private struct LibraryFile: Transferable {
    let archive: JournalLibraryArchive
    var historyOffline = false

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { item in
            SentTransferredFile(item.archive.url, allowAccessingOriginalFile: false)
        }
        // iOS stages this representation before applying fileExporter's default name.
        .suggestedFileName("BananaJournal.zip")
    }

    static func prepare(entries: [JournalEntry], markdown: URL, media: URL,
                        connection: (bookmark: Data, useChild: Bool)?, progress: JournalProgress?) throws -> Self {
        if let connection {
            var opened = false
            do {
                return try SyncAccess.withFolder(connection.bookmark) { folder, _ in
                    opened = true
                    let root = connection.useChild ? folder.appendingPathComponent("蕉记", isDirectory: true) : folder
                    return Self(archive: try JournalLibraryArchive.create(entries: entries, markdown: markdown,
                                                                         media: media, historyRoot: root, progress: progress))
                }
            } catch {
                // An unavailable bookmark should not prevent a complete local export.
                if opened || error is CancellationError { throw error }
            }
        }
        return Self(archive: try JournalLibraryArchive.create(entries: entries, markdown: markdown,
                                                             media: media, progress: progress),
                    historyOffline: connection != nil)
    }
}

private enum SelectionKind {
    case logseq, backup, database, history, library, mediaSource
    var types: [UTType] {
        switch self {
        case .backup: return [.json]
        case .database: return [UTType(filenameExtension: "sqlite") ?? .database, .database]
        case .history: return [UTType(filenameExtension: "bak") ?? .data, .database]
        case .logseq, .library, .mediaSource: return [.folder]
        }
    }
}

private struct ImportReview: Sendable {
    let items: [JournalEntry]
    let earlier: [UUID: String]
    let summary: String
    let warnings: [String]
    var transfer: JournalTransfer?
    var library: URL?
    var incomingMedia: Set<JournalMedia> = []
    var repairs: [JournalEntry] = []

    static func read(_ url: URL, type: SelectionKind, existing: [JournalEntry], localMedia: URL,
                     progress: JournalProgress?) throws -> Self {
        try SyncAccess.access(url) {
            if type == .history {
                let old = try JournalDatabase.readSnapshot(at: url)
                let recovered = try JournalTransfer.recover(old, existing: existing)
                return ImportReview(items: recovered, earlier: [:],
                                    summary: "可找回 \(recovered.count) 条旧记录。现有版本会保留，已存在的相同内容会跳过。", warnings: [])
            }
            if type == .database || type == .library {
                let incoming = try type == .library ? JournalLibraryArchive.read(from: url) : JournalDatabase.readSnapshot(at: url)
                let merge = try JournalTransfer(existing: existing, incoming: incoming)
                let changed = Set(merge.replacements.map(\.id))
                let earlier = Dictionary(uniqueKeysWithValues: existing.lazy.filter { changed.contains($0.id) }
                    .map { ($0.id, $0.markdownWithMedia) })
                let media = Set(incoming.lazy.flatMap(\.media))
                // A retry after a missing or lost original should work even
                // when every entry in the archive already exists locally.
                let repairs = type == .library ? JournalTransfer.missingMedia(existing: existing, available: media,
                                                                              in: localMedia) : []
                var warnings = [String]()
                if merge.conflicts > 0 { warnings.append("有 \(merge.conflicts) 处并发修改。勾选更新后会保留两份正文，否则跳过这些冲突。") }
                return ImportReview(items: merge.additions + merge.replacements, earlier: earlier,
                                    summary: "共 \(incoming.count) 条。可添加 \(merge.additions.count) 条，更新 \(merge.replacements.count) 条。",
                                    warnings: warnings, transfer: merge,
                                    library: type == .library ? url : nil,
                                    incomingMedia: media, repairs: repairs)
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
                .filter { incoming.contains($0.id) }.map { ($0.id, $0.markdownWithMedia) })
            return ImportReview(items: plan.entries, earlier: earlier,
                                summary: "新增 \(plan.added) 条，更新 \(plan.updated) 条，跳过 \(plan.skipped) 条。",
                                warnings: warnings)
        }
    }
}

#if os(macOS)
extension Notebook {
    /// Reveal the daily Markdown files without granting another app access.
    func revealJournalFolder() -> String? {
        do {
            try FileManager.default.createDirectory(at: journalFolder, withIntermediateDirectories: true)
            return NSWorkspace.shared.open(journalFolder) ? nil : "无法打开日记文件夹。"
        } catch { return error.localizedDescription }
    }
}
#endif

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
    @State private var archive: LibraryFile?
    @State private var mediaSource: URL?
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
            HStack(spacing: JournalStyle.Space.small) {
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
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                if page == .home && report == nil {
                    Text(verbatim: JournalVersion.display)
                        .font(JournalStyle.TypeStyle.label).monospacedDigit().foregroundStyle(Color.quiet)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .accessibilityIdentifier("settings.version")
                    Spacer(minLength: JournalStyle.Space.tight)
                    UpdateButton().fixedSize().disabled(busy)
                } else {
                    Spacer()
                }
                ToolButton(icon: JournalIcon.close, label: "关闭") { dismiss() }.disabled(busy)
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.medium)
            if busy {
                VStack(spacing: JournalStyle.Space.small) {
                    HStack {
                        Text(workTitle)
                        Spacer()
                        if total > 0 { Text("\(processed) / \(total)").monospacedDigit().fixedSize() }
                    }.font(.callout)
                    if total > 0 { ProgressView(value: Double(processed), total: Double(total)) }
                    else { ProgressView().progressViewStyle(.linear) }
                }.padding(.horizontal, JournalStyle.sheetInset).padding(.bottom, JournalStyle.Space.medium)
            }
            settingsScroll {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    if let errorText { Text(errorText).foregroundStyle(Color.destructive) }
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
                            actionGroup {
                                #if os(macOS)
                                settingRow("在访达中打开日记", JournalIcon.folder) {
                                    errorText = book.revealJournalFolder()
                                }
                                rowDivider
                                #else
                                Text("在「文件 → 我的 iPhone 或 iPad → 蕉记 → Journals」打开日记。")
                                    .padding(JournalStyle.Space.small)
                                #endif
                                settingRow("重新读取 Markdown", JournalIcon.refresh) {
                                    feedback = nil
                                    errorText = nil
                                    if book.refreshFiles() { feedback = "已读取最新日记。" }
                                    else { errorText = book.problem ?? "请在同步完成后再试。"; book.problem = nil }
                                }.disabled(book.syncing)
                            }
                            Text("每天一份 Markdown。外部编辑时请保留记录之间的注释。").font(.callout)
                            actionGroup {
                                settingRow("导出整库 ZIP", JournalIcon.archive) { prepareBackup() }
                                rowDivider
                                settingRow("从解压的整库文件夹恢复", JournalIcon.folder) { pick(.library) }
                            }.disabled(book.syncing || book.readOnly)
                            Text("ZIP 未加密，包含 Markdown 原文、JSON、SQLite、图片和视频、回收站，以及已连接 iCloud 的本机历史备份。不含草稿和密钥。请保存在私人位置。").font(.callout)
                            Text("恢复时先解压，选择包含 BananaJournal.json 的文件夹。确认后合并到本机，原文件夹保持不变。").font(.callout)
                            actionGroup {
                                settingRow("从旧版 JSON 备份恢复", JournalIcon.history) { pick(.backup) }
                            }.disabled(book.syncing || book.readOnly)
                        case .database:
                            section { databaseControls }
                        }
                    }
                }
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(4)
                .padding(.horizontal, JournalStyle.sheetInset).padding(.bottom, JournalStyle.Space.regular)
                .disabled(busy).journalScrollContent()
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
        .fileExporter(isPresented: $exporting, item: archive, contentTypes: [.zip],
                      defaultFilename: "BananaJournal-\(book.today).zip") { result in
            defer { archive = nil }
            do {
                _ = try result.get()
                feedback = "整库 ZIP 已导出。"
                var warnings = archive?.archive.warnings ?? []
                if archive?.historyOffline == true { warnings.append("iCloud 未连接，本次未包含历史备份。") }
                if !warnings.isEmpty { errorText = warnings.joined(separator: "\n") }
            } catch { errorText = error.localizedDescription }
        } onCancellation: { archive = nil }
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

    private func settingsScroll<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                content().id("settingsTop")
            }
            .onChange(of: [errorText, feedback]) {
                guard errorText != nil || feedback != nil else { return }
                proxy.scrollTo("settingsTop", anchor: .top)
            }
        }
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
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            groupTitle(title)
            actionGroup(rows)
        }
    }

    private func actionGroup<Content: View>(@ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { rows() }
            .padding(.horizontal, JournalStyle.Space.small)
            .padding(.vertical, JournalStyle.Space.tight)
            .paperSurface(radius: JournalStyle.Radius.button)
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
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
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
                        .lineLimit(2).minimumScaleFactor(0.9).multilineTextAlignment(.trailing)
                }
                Image(systemName: JournalIcon.forward).font(JournalStyle.menuChevron).foregroundStyle(Color.hint)
            }
            .frame(minHeight: JournalStyle.rowHeight)
            .padding(.horizontal, JournalStyle.Space.small).contentShape(Rectangle())
        }
        .buttonStyle(JournalActionStyle(hover: destructive ? .destructive.opacity(0.08) : .hover,
                                        pressed: destructive ? .destructive.opacity(0.15) : .pressed))
        .accessibilityLabel(title).accessibilityValue(detail)
    }

    @ViewBuilder private var resetOptions: some View {
        let trashed = book.entries.lazy.filter { $0.deletedAt != nil }.count
        section {
            Label(book.readOnly ? "无法核对本机记录数量" :
                    "本机 \(book.entries.count - trashed) 条记录，回收站 \(trashed) 条",
                  systemImage: JournalIcon.trash)
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.ink)
            Text("永久清除本机日记、草稿、蕉记管理的图片和视频、标签、双链、SQLite 和索引，恢复默认设置并返回首次引导。此操作无法撤销。")
            if !book.entries.isEmpty && !book.readOnly {
                action("先导出整库 ZIP", JournalIcon.exportFile) { prepareBackup() }
                Text("未加密，含回收站、媒体与可用的本机历史备份，不含草稿和密钥。").font(.caption)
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
            Text("索引不可用，当前直接检索正文。请尝试重建索引。").foregroundStyle(Color.caution)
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
        Text("「日记与迁移」中的整库 ZIP 含 SQLite 和媒体原件。单独导入数据库时，可能还需选择原件所在的整库文件夹。")
        action("导入 SQLite 数据库", JournalIcon.databaseImport) { pick(.database) }
            .disabled(book.syncing || book.readOnly)
    }

    private func checkKey() {
        let provider = InsightPreferences.load(in: book.insightDefaults).provider
        let active = try? InsightKey.isConfigured(provider)
        providerStatus = active == false ? "可选 · 也能用自己的 AI" :
            provider.rawValue + (active == true ? " · 已配置" : " · 需解锁")
        // Keep removal available even if the keychain is temporarily locked.
        hasKey = InsightProvider.allCases.contains { (try? InsightKey.isConfigured($0)) != false }
    }

    @ViewBuilder private var syncOptions: some View {
        section {
            Label("Markdown、SQLite 与媒体", systemImage: JournalIcon.cloudBackup)
                .font(.headline).foregroundStyle(Color.ink)
            Text("在 Mac 和 iPhone 上选择同一个私人 iCloud 云盘文件夹。保存后自动备份每日文件，并合并两端的记录。")
            if book.mode != .local { Text("明文数据库含回收站。密钥和草稿只留在本机。").font(.callout) }
        }
        if book.mode == .local {
            CloudFolderPicker()
        } else {
            if book.syncing { Label("正在合并日记…", systemImage: JournalIcon.rebuild) }
            else if let issue = book.syncIssue { Text(issue).foregroundStyle(Color.caution) }
            else if let last = book.lastSync { Text("上次写入  " + last.formatted(date: .abbreviated, time: .shortened)) }
            HStack {
                Button("立即同步") { book.sync() }.buttonStyle(JournalButton())
                Spacer()
                Button(role: .destructive) { disconnecting = true } label: {
                    Text("停止同步").font(JournalStyle.TypeStyle.action).foregroundStyle(Color.destructive)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(minHeight: JournalStyle.actionHeight).contentShape(Rectangle())
                }
                .buttonStyle(JournalActionStyle(hover: .destructive.opacity(0.08), pressed: .destructive.opacity(0.15)))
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
        return LazyVStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            Text(value.summary).font(.headline).foregroundStyle(Color.ink)
            if !value.repairs.isEmpty {
                Text("将为已有记录补回 \(value.repairs.reduce(0) { $0 + $1.media.count }) 个缺失的媒体原件。")
            }
            if !value.earlier.isEmpty {
                Toggle("同时更新已有记录", isOn: $acceptEdits)
                    .foregroundStyle(Color.ink)
                Text(value.transfer != nil ? "将按记录编号合并。请核对正文和回收站状态，关闭此选项可只导入新增记录。" : "同名笔记库或同一天的块顺序变化可能影响匹配。请核对下方原文与来源，关闭此选项可只导入新增记录。")
            }
            if !value.warnings.isEmpty {
                Text(value.warnings.prefix(8).joined(separator: "\n")).foregroundStyle(Color.caution)
                if value.warnings.count > 8 { Text("还有 \(value.warnings.count - 8) 个问题。") }
            }
            if selected.contains(where: { !$0.media.isEmpty }) && value.library == nil {
                Text(mediaSource == nil ? "记录包含图片或视频。若本机尚无原件，请选择含 Media 目录的解压文件夹或日记库。" : "已选择媒体来源。")
                action("选择媒体来源文件夹", JournalIcon.folder) { pick(.mediaSource) }
            }
            HStack {
                Button("返回") { book.importing = false; report = nil; mediaSource = nil }.buttonStyle(JournalButton(primary: false))
                Spacer()
                Button("确认导入") {
                    let progress = begin("正在恢复媒体和日记…")
                    Task {
                        defer { busy = false }
                        do {
                            try await importSelection(selected, review: value, progress: progress.report)
                            book.showSettings = false
                            book.importing = false
                            book.message = selected.isEmpty ? "已补回缺失的媒体原件" : "已导入 \(selected.count) 条记录"
                            dismiss()
                        } catch { errorText = error.localizedDescription }
                    }
                }.buttonStyle(JournalButton()).disabled(selected.isEmpty && value.repairs.isEmpty)
            }
            ForEach(value.items.filter { value.earlier[$0.id] != nil }) { item in
                reviewRow(item.day + (item.deletedAt == nil ? " · 更新" : " · 移至回收站")) {
                    Text("原文").font(JournalStyle.TypeStyle.caption)
                    Text(verbatim: value.earlier[item.id] ?? "")
                    Text("来源").font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.leaf)
                        .padding(.top, JournalStyle.Space.tight)
                    Text(verbatim: item.markdownWithMedia).foregroundStyle(Color.ink)
                }
            }
            ForEach(value.transfer?.conflictCopies ?? []) { item in
                reviewRow(item.day + " · 同时保留的副本" + (item.deletedAt == nil ? "" : " · 回收站")) {
                    Text(verbatim: item.markdownWithMedia)
                }
            }
            if additions.count > 25 { Text("仅预览前 25 条新增记录。").font(.caption) }
            ForEach(additions.prefix(25)) { item in
                reviewRow(item.day + (item.deletedAt == nil ? "" : " · 回收站")) {
                    Text(verbatim: String(item.markdownWithMedia.prefix(160))).foregroundStyle(Color.ink).lineLimit(3)
                }
            }
        }
    }

    private func reviewRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Divider()
            Text(verbatim: title).font(JournalStyle.TypeStyle.label).monospacedDigit()
                .foregroundStyle(Color.quiet).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) { content() }
            .frame(maxWidth: .infinity, alignment: .leading).padding(JournalStyle.Space.regular)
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
        guard !book.syncing, !book.importing else { errorText = "请在同步或导入完成后再试。"; return }
        let progress = begin("正在打包日记和媒体…")
        let entries = book.entries, markdown = book.journalFolder, media = book.mediaFolder
        let connection = book.backupAccess()
        book.importing = true
        Task {
            defer { busy = false; book.importing = false }
            do {
                archive = try await Task.detached(priority: .userInitiated) {
                    try LibraryFile.prepare(entries: entries, markdown: markdown, media: media,
                                            connection: connection, progress: progress.report)
                }.value
                exporting = true
            } catch { errorText = error.localizedDescription }
        }
    }

    private func importSelection(_ selected: [JournalEntry], review: ImportReview,
                                 progress: JournalProgress?) async throws {
        let entries = selected + review.repairs
        let local = book.mediaFolder
        let installed = try await restoreMedia(entries, review: review)
        do {
            try await Task.detached(priority: .userInitiated) {
                try JournalTransfer.validateMedia(for: entries, in: local)
            }.value
            if !selected.isEmpty { try await book.merge(selected, progress: progress) }
        } catch {
            if !installed.isEmpty {
                let current = book.entries, draft = book.draft, markdown = book.journalFolder
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try JournalTransfer.rollbackMedia(installed, existing: current, draft: draft,
                                                          markdown: markdown, in: local)
                    }.value
                } catch {
                    feedback = "无法核对所有原件，已保留未确认的媒体文件。"
                }
            }
            throw error
        }
    }

    private func restoreMedia(_ entries: [JournalEntry], review: ImportReview) async throws -> [JournalMedia: String] {
        guard entries.contains(where: { !$0.media.isEmpty }) else { return [:] }
        let source = review.library ?? mediaSource
        let local = book.mediaFolder
        guard let source else { return [:] }
        return try await Task.detached(priority: .userInitiated) {
            // A conflict copy can refer exclusively to this device's own media.
            let incoming = entries.compactMap { entry -> JournalEntry? in
                var copy = entry
                if review.transfer != nil { copy.media = entry.media.filter { review.incomingMedia.contains($0) } }
                return copy.media.isEmpty ? nil : copy
            }
            return try SyncAccess.access(source) {
                try FolderSync.restoreMedia(for: incoming, from: source, to: local)
            }
        }.value
    }

    private func pick(_ value: SelectionKind) {
        kind = value
        if value != .mediaSource {
            acceptEdits = false
            mediaSource = nil
        }
        feedback = nil
        errorText = nil
        picking = true
    }

    private func process(_ url: URL) {
        if kind == .mediaSource { mediaSource = url; return }
        guard !book.syncing else { errorText = "请在同步结束后再试。"; return }
        book.importing = true
        let progress = begin("正在读取并核对记录…")
        let values = book.entries
        let local = book.mediaFolder
        let choice = kind
        Task {
            do {
                report = try await Task.detached(priority: .userInitiated) {
                    try ImportReview.read(url, type: choice, existing: values, localMedia: local, progress: progress.report)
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
    @Environment(\.isEnabled) private var enabled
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
                    .strokeBorder(selected ? Color.leaf : hovering && enabled ? .leaf.opacity(0.5) : .clear,
                                  lineWidth: selected ? 2 : 1))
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
