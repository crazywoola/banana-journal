import SwiftUI
import JournalCore

/// Only explicit selections become part of a request. Local matches are suggestions,
/// and neither opening a sheet nor adding a key starts network activity.
struct InsightPanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    private let focus: String?
    private let candidates: [JournalEntry]
    @State private var selected: [JournalEntry]
    @State private var related: [JournalEntry]?
    @State private var prompt = InsightPrompt.connections
    @State private var configured = false
    @State private var destination = InsightPreferences()
    @State private var settingKey = false
    @State private var choosing = false
    @State private var issue: String?
    @State private var request: Task<Void, Never>?
    @State private var result: String?
    @State private var saved = false
    @State private var discarding = false
    @State private var compare = false
    @State private var original: JournalEntry?
    @State private var sourceHeight: CGFloat = 0

    private var sheetHeight: CGFloat {
        // Leave the controls in place during review. Only grow for longer sources.
        guard focus != nil else { return 620 }
        return min(620, max(448, sourceHeight + 180))
    }

    init(entry: JournalEntry) {
        self.init(entries: [entry])
    }

    /// Preselection only. Request generation remains behind the explicit Send action.
    init(entries: [JournalEntry], focus: String? = nil) {
        self.focus = focus
        var seen = Set<UUID>()
        let live = entries.filter { $0.deletedAt == nil && !$0.text.isEmpty && seen.insert($0.id).inserted }
        candidates = live
        var accepted = [JournalEntry]()
        var warning: String?
        for item in live {
            do {
                _ = try JournalInsights.preview(accepted + [item])
                accepted.append(item)
            } catch {
                let message = (error as? JournalInsightError)?.errorDescription ?? "这条记录无法发送。"
                warning = live.count > 1 ? "部分记录未勾选。" + message : message
            }
        }
        _selected = State(initialValue: accepted)
        _issue = State(initialValue: warning)
    }

    private var ordered: [JournalEntry] {
        selected.sorted { JournalEntry.newestFirst($1, $0) }
    }

    private var ids: Set<UUID> { Set(selected.map(\.id)) }
    private var total: Int { selected.reduce(0) { $0 + $1.text.count } }
    private var busy: Bool { request != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: JournalIcon.insights)
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(Color.leaf)
                Text(focus == nil ? "关联洞察" : "AI 洞察").font(JournalStyle.TypeStyle.sheetTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                if result == nil && original == nil {
                    ToolButton(icon: JournalIcon.key, label: "设置供应商、模型和密钥") { issue = nil; settingKey = true }
                        .disabled(busy)
                }
                ToolButton(icon: JournalIcon.close, label: "关闭") { close() }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.medium)
            // Keep the list mounted so returning from a long record restores its position.
            review
                .opacity(original == nil ? 1 : 0)
                .disabled(original != nil).allowsHitTesting(original == nil)
                .accessibilityHidden(original != nil)
                .overlay {
                    if let original {
                        AIOriginalReader(day: original.day, count: original.text.count, segments: [original.text]) {
                            self.original = nil
                        }
                    }
                }
        }
        .foregroundStyle(Color.ink).background(Color.canvas).tint(Color.leaf)
        .sheetSize(536, sheetHeight)
        .sheet(isPresented: $settingKey, onDismiss: checkKey) { KeyPanel() }
        .sheet(isPresented: $choosing) {
            RecordPicker(pending: selected) { choices in
                selected = choices
                issue = nil
            }
        }
        .interactiveDismissDisabled(busy || (result != nil && !saved))
        .confirmationDialog("关闭后将丢弃未保存的洞察。", isPresented: $discarding, titleVisibility: .visible) {
            Button("丢弃并关闭", role: .destructive) { dismiss() }
        }
        .onAppear(perform: checkKey)
        .onDisappear { request?.cancel() }
        .task {
            guard focus == nil else { return }
            let history = book.entries
            guard let current = candidates.first else { related = []; return }
            let previous = Set(candidates.map(\.id))
            let work = Task.detached(priority: .userInitiated) {
                JournalSuggestions(text: current.text, entries: history, excluding: current.id).related
                    .filter { !previous.contains($0.id) }
            }
            related = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
        }
    }

    private var review: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    if let result {
                        if let focus { topicHeading(focus) }
                        response(result)
                        reviewedSources
                    } else {
                        presets
                        selection
                        if focus == nil { suggestions }
                    }
                }
                .padding(.horizontal, JournalStyle.sheetInset).padding(.bottom, JournalStyle.Space.regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(busy).journalScrollContent()
                #if os(macOS)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if focus != nil, result == nil, height > sourceHeight { sourceHeight = ceil(height) }
                }
                #endif
            }
            .id(result == nil).scrollBounceBehavior(.basedOnSize)
            Divider()
            controls
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            // Keep the four presets in one row or two even rows on narrow phones.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: JournalStyle.Space.tight) { promptButtons }
                    .frame(minWidth: 4 * 76 + 3 * JournalStyle.Space.tight)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: JournalStyle.Space.tight), count: 2),
                          spacing: JournalStyle.Space.tight) { promptButtons }
            }
            Text(focus != nil && prompt == .connections ? "找出与这个主题最相关的一两个联系，附上日期和依据。" : prompt.detail).font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(3)
        }
    }

    private var promptButtons: some View {
        ForEach(InsightPrompt.allCases, id: \.rawValue) { item in
            let active = prompt == item
            Button {
                prompt = item
                issue = nil
            } label: {
                Text(item.title).font(JournalStyle.TypeStyle.action)
                    .foregroundStyle(active ? Color.leaf : .quiet)
                    .frame(maxWidth: .infinity, minHeight: JournalStyle.fieldHeight)
            }
            .buttonStyle(JournalActionStyle(selected: active))
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private func topicHeading(_ topic: String) -> some View {
        Label { Text(verbatim: topic).font(JournalStyle.TypeStyle.section) } icon: {
            Image(systemName: JournalIcon.center)
        }
        .foregroundStyle(Color.leaf)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack(alignment: .firstTextBaseline, spacing: JournalStyle.Space.small) {
                if let focus {
                    topicHeading(focus)
                    Spacer(minLength: 0)
                }
                Text("待发送 · \(selected.count) 条")
                    .font(JournalStyle.TypeStyle.action).monospacedDigit()
                    .foregroundStyle(focus == nil ? Color.ink : .quiet)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                if focus == nil {
                    Spacer()
                    Button { choosing = true } label: {
                        Label("添加记录", systemImage: JournalIcon.add)
                            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                    }.buttonStyle(JournalActionStyle())
                }
            }
            if selected.isEmpty {
                Text("请勾选要分析的记录。").font(.callout).foregroundStyle(Color.quiet)
            }
            if selected.contains(where: { !$0.media.isEmpty }) {
                Text("只发送日期与正文，图片和视频留在日记库。")
                    .font(.callout).foregroundStyle(Color.quiet)
            }
            ForEach(focus == nil ? ordered : candidates) { item in
                let checked = ids.contains(item.id)
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    Button { InsightPanel.toggle(item, in: $selected, warning: $issue) } label: {
                        HStack {
                            Image(systemName: checked ? JournalIcon.success : JournalIcon.option)
                                .font(.system(size: 19)).foregroundStyle(checked ? Color.leaf : .quiet)
                            Text(verbatim: item.day).font(JournalStyle.TypeStyle.label).monospacedDigit()
                            Spacer(minLength: 0)
                            Text(checked ? "取消勾选" : "勾选").font(JournalStyle.TypeStyle.caption)
                        }
                        .foregroundStyle(Color.quiet)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle())
                    .accessibilityLabel((checked ? "取消勾选 " : "勾选 ") + item.day + " 的记录")
                    .accessibilityIdentifier("insight.selection")
                    .accessibilityAddTraits(checked ? .isSelected : [])
                    sourceText(item)
                        .padding(.horizontal, JournalStyle.Space.small).padding(.bottom, JournalStyle.Space.small)
                }
                .padding(JournalStyle.Space.small)
                .paperSurface(radius: JournalStyle.Radius.button)
            }
        }
    }

    private func sourceText(_ item: JournalEntry) -> some View {
        let preview = item.text.prefix(180)
        let long = preview.endIndex != item.text.endIndex || preview.filter(\.isNewline).count > 4
        return VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            Text(verbatim: long ? String(preview) : item.text)
                .font(.system(size: 15)).lineSpacing(4).lineLimit(long ? 4 : nil)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if long {
                HStack {
                    Text("\(item.text.count) 字").monospacedDigit()
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    Spacer()
                    AIOriginalButton { original = item }.padding(.trailing, -JournalStyle.Space.small)
                }
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let options = (candidates + (related ?? [])).filter { !$0.text.isEmpty && !ids.contains($0.id) }
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                Text("本机推荐 · 未勾选").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                    .accessibilityAddTraits(.isHeader)
                ForEach(options) { item in
                    InsightPanel.candidate(item, checked: false) { InsightPanel.toggle(item, in: $selected, warning: $issue) }
                }
            }
        } else if related == nil {
            ProgressView("正在本机查找相关记录…").controlSize(.small)
        }
    }

    private struct RecordPicker: View {
        @Environment(Notebook.self) private var book
        @Environment(\.dismiss) private var dismiss
        @FocusState private var searching: Bool
        @State private var matches: [JournalEntry]?
        private struct Filter: Equatable {
            let query: String
            let revision: Int
        }
        @State var pending: [JournalEntry]
        @State private var pickerIssue: String?
        @State private var query = ""
        let commit: ([JournalEntry]) -> Void

        var body: some View {
            let filter = Filter(query: query, revision: book.libraryRevision)
            let chosen = Set(pending.map(\.id))
            let characters = pending.reduce(0) { $0 + $1.text.count }
            return VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                    HStack(spacing: JournalStyle.Space.small) {
                        Text("添加记录").font(JournalStyle.TypeStyle.sheetTitle).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button("取消") { dismiss() }
                            .buttonStyle(JournalButton(primary: false)).keyboardShortcut(.cancelAction)
                        Button("完成") {
                            commit(pending)
                            dismiss()
                        }.buttonStyle(JournalButton())
                    }
                    JournalSearchField(title: "搜索正文或日期", text: $query, focused: $searching)
                    Text("已选 \(pending.count)/\(JournalInsights.maxEntries) 条，\(characters)/\(JournalInsights.maxCharacters) 字。单条最多 \(JournalInsights.maxEntryCharacters) 字。")
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    if let pickerIssue { Text(pickerIssue).font(.callout).foregroundStyle(Color.caution) }
                }
                .padding(.horizontal, JournalStyle.sheetInset)
                ScrollView {
                    LazyVStack(spacing: JournalStyle.Space.tight) {
                        if let matches {
                            if matches.isEmpty { Text("没有匹配的记录").foregroundStyle(Color.quiet).padding() }
                            ForEach(matches) { item in
                                InsightPanel.candidate(item, checked: chosen.contains(item.id)) {
                                    InsightPanel.toggle(item, in: $pending, warning: $pickerIssue)
                                }
                            }
                        } else {
                            ProgressView("正在本机查找…").controlSize(.small).padding()
                        }
                    }
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .journalScrollContent()
                }
                .id(filter.query)
                .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
                .task(id: filter) {
                    matches = nil
                    if !filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(140)) }
                    guard !Task.isCancelled else { return }
                    let snapshot = book.entries
                    let work = Task.detached(priority: .userInitiated) {
                        try JournalInsights.candidates(in: snapshot, matching: filter.query).filter { !$0.text.isEmpty }
                    }
                    let found = await withTaskCancellationHandler {
                        try? await work.value
                    } onCancel: { work.cancel() }
                    guard !Task.isCancelled, filter.revision == book.libraryRevision, filter.query == query else { return }
                    matches = found
                }
            }
            .padding(.vertical, JournalStyle.Space.regular)
            .sheetSize(472, 540)
            .foregroundStyle(Color.ink).background(Color.canvas).tint(Color.leaf)
        }
    }

    private static func candidate(_ item: JournalEntry, checked: Bool, select: @escaping () -> Void) -> some View {
        let tooLong = item.text.prefix(JournalInsights.maxEntryCharacters).endIndex != item.text.endIndex
        return Button(action: select) {
            HStack(spacing: JournalStyle.Space.medium) {
                Image(systemName: checked ? JournalIcon.success : JournalIcon.option)
                    .font(.system(size: 19)).foregroundStyle(checked ? Color.leaf : .hint)
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    HStack(spacing: JournalStyle.Space.small) {
                        Text(verbatim: item.day).monospacedDigit().foregroundStyle(Color.quiet)
                        if tooLong { Text("超过单条字数上限").foregroundStyle(Color.caution) }
                    }
                    .font(JournalStyle.TypeStyle.caption)
                    Text(verbatim: String(item.text.prefix(100)))
                        .font(JournalStyle.TypeStyle.body).lineLimit(2).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(JournalStyle.Space.small)
        }
        .buttonStyle(JournalActionStyle(selected: checked))
        .disabled(tooLong && !checked)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    @ViewBuilder private var reviewedSources: some View {
        Button { compare.toggle() } label: {
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: compare ? JournalIcon.expand : JournalIcon.forward)
                Text("对照原文 · \(selected.count) 条")
            }
            .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle())
        if compare {
            ForEach(ordered) { source in
                VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                    Text(verbatim: source.day).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    sourceText(source)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(JournalStyle.Space.medium)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
            }
        }
    }

    private func response(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            Text("\(prompt.title) · \(selected.count) 条记录").font(.headline).foregroundStyle(Color.leaf)
            Text(verbatim: text).font(.system(size: 16)).lineSpacing(5).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: destination.provider.rawValue + " · " + destination.model).font(.caption).foregroundStyle(Color.quiet)
        }
        .padding(JournalStyle.Space.regular).paperSurface(radius: JournalStyle.Radius.button)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            if let issue { Text(issue).font(.callout).foregroundStyle(Color.caution) }
            if let result {
                HStack {
                    if saved {
                        Label("已保存到今天", systemImage: JournalIcon.success).foregroundStyle(Color.leaf)
                        Spacer()
                        Button("完成") { dismiss() }.buttonStyle(JournalButton())
                    } else {
                        Text(focus == nil ? "保留原记录和草稿" : "自动附上原文链接").font(.footnote).foregroundStyle(Color.quiet)
                        Spacer()
                        Button("保存为新记录") { save(result) }.buttonStyle(JournalButton()).fixedSize()
                    }
                }
            } else if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("\(destination.provider.rawValue) 正在生成洞察…")
                    Spacer()
                    Button("取消请求") { cancel() }.buttonStyle(JournalButton(primary: false)).fixedSize()
                }
            } else {
                Button {
                    issue = nil
                    settingKey = true
                } label: {
                    HStack(spacing: JournalStyle.Space.small) {
                        Text(verbatim: destination.provider.rawValue + " · " + destination.model)
                            .multilineTextAlignment(.leading).lineLimit(2).truncationMode(.middle)
                        Image(systemName: JournalIcon.forward).font(.caption)
                    }
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                    .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                }
                .buttonStyle(JournalActionStyle()).padding(.leading, -JournalStyle.Space.small)
                .accessibilityHint("更换供应商或模型")
                HStack(spacing: JournalStyle.Space.small) {
                    Text(focus == nil ? "仅发送所选记录的日期与全文，共 \(total) 字。API 按量计费。" :
                         "发送中心主题、所选日期与全文，共 \(total) 字。API 按量计费。")
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if configured {
                        Button("发送至 \(destination.provider.rawValue)") { send() }
                            .buttonStyle(JournalButton()).fixedSize().disabled(selected.isEmpty)
                            .accessibilityIdentifier("insight.send")
                    } else {
                        Button("设置 API 密钥") { issue = nil; settingKey = true }.buttonStyle(JournalButton()).fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, JournalStyle.sheetInset)
        .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.sheetInset)
    }

    private static func toggle(_ item: JournalEntry, in selection: Binding<[JournalEntry]>, warning: Binding<String?>) {
        warning.wrappedValue = nil
        if selection.wrappedValue.contains(where: { $0.id == item.id }) {
            selection.wrappedValue.removeAll { $0.id == item.id }
        } else {
            do {
                _ = try JournalInsights.preview(selection.wrappedValue + [item])
                selection.wrappedValue.append(item)
            } catch {
                warning.wrappedValue = (error as? LocalizedError)?.errorDescription ?? "这条记录无法发送。"
            }
        }
    }

    private func checkKey() {
        destination = InsightPreferences.load(in: book.insightDefaults)
        do { configured = try InsightKey.isConfigured(destination.provider) }
        catch { configured = false; issue = "无法访问钥匙串，请解锁设备后重试。" }
    }

    private func send() {
        guard !busy, configured, !selected.isEmpty else { return }
        issue = nil
        let snapshot = ordered
        do {
            try book.checkInsightSources(snapshot)
            _ = try JournalInsights.preview(snapshot)
        }
        catch { show(error); return }
        request = Task { [prompt, destination] in
            do {
                let output = try await InsightKey.generate(snapshot, prompt: prompt, destination: destination, focus: focus)
                guard !Task.isCancelled else { return }
                result = output
            } catch {
                guard !Task.isCancelled else { return }
                show(error)
                checkKey()
            }
            request = nil
        }
    }

    private func show(_ error: Error) {
        issue = (error as? LocalizedError)?.errorDescription ?? "无法生成洞察，请稍后重试。"
    }

    private func save(_ text: String) {
        guard !saved else { return }
        do {
            if focus != nil {
                try book.saveInsightCopy(text, sources: ordered)
            } else if !book.quickPost(text: text, mood: nil) {
                throw InsightReviewError.unavailable
            }
            saved = true
            issue = nil
        } catch { show(error) }
    }

    private func cancel() {
        request?.cancel()
        request = nil
        issue = "已取消等待。已发出的请求仍可能产生费用。"
    }

    private func close() {
        if result != nil && !saved { discarding = true }
        else { request?.cancel(); dismiss() }
    }
}
