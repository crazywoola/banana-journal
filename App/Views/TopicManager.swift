import SwiftUI
import JournalCore

struct TopicManager: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searchFocused: Bool
    @Binding var filter: Filter
    @State private var results: Results?
    @Binding var selected: String?
    @Binding var listPosition: String?
    @State private var pending: Confirmation?
    @State private var busy = false
    @State private var notice: String?
    @State private var issue: String?

    struct Filter: Hashable, Sendable {
        var query = ""
        var scope = TagLibrary.Scope.all
        var order = TagLibrary.Order.frequency
        // Keep disclosure state alongside the search when visiting the graph.
        var collapsed = Set<String>()

        var label: String {
            switch order {
            case .frequency: "按频次"
            case .name: "按名称"
            case .hierarchy: "按层级"
            }
        }
    }

    private struct Request: Hashable, Sendable {
        let revision: Int
        let filter: Filter
    }

    // Opening and closing a group changes only the presentation.
    private var request: Request {
        Request(revision: book.libraryRevision,
                filter: Filter(query: filter.query, scope: filter.scope, order: filter.order))
    }

    /// Filtering and all text processing happen off the main actor. Keep the
    /// selection by name, so changes refresh the rows and both counts together.
    private struct Results: Sendable {
        let request: Request
        let library: TagLibrary
        let groups: [TagLibrary.Group]
        let byName: [String: TagLibrary.Topic]

        var grouped: Bool { groups.count > 1 || groups.first?.id.isEmpty == false }

        init(library: TagLibrary, request: Request) {
            self.request = request
            self.library = library
            let filter = request.filter
            groups = library.groups(search: filter.query, scope: filter.scope, order: filter.order)
            byName = Dictionary(uniqueKeysWithValues: groups.lazy.flatMap(\.topics).map { ($0.id, $0) })
        }
    }

    private struct Confirmation: Identifiable, Sendable {
        let id = UUID()
        let action: TagLibrary.Action
        let topic: TagLibrary.Topic
        // A refresh while the alert is open must not expand the confirmed set.
        let library: TagLibrary

        var title: String {
            action == .removeTag ? "仅移除标签「#\(topic.id)」？" : "将 \(topic.count) 条记录移入回收站？"
        }

        var message: String {
            if action == .removeTag {
                return "将从 \(topic.tagged) 条记录中移除这个标签。保留正文、双链和子标签。只含此标签的记录将保留为空白。"
            }
            return "「\(topic.id)」关联的 \(topic.count) 条记录将整条移入回收站，包括通过同名双链关联的记录。子主题不会单独计入。可在回收站恢复。"
        }
    }

    private var changesUnavailable: Bool {
        results?.request != request || book.readOnly || book.savingBatch || book.syncing ||
            book.importing || book.editing != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if let issue {
                feedback(issue, icon: JournalIcon.warning)
            } else if let notice {
                feedback(notice, icon: JournalIcon.circleCheck)
            } else if busy {
                ProgressView("正在保存…").controlSize(.small).padding(.bottom, 10)
            }
            GeometryReader { proxy in
                let split = proxy.size.width >= JournalStyle.topicBrowserSplit
                let narrow = proxy.size.width < JournalStyle.topicSplit
                let gap = narrow ? JournalStyle.Space.small : JournalStyle.Space.regular
                if let results {
                    let choice = selected.flatMap { results.byName[$0] }
                    if results.library.topics.isEmpty {
                        placeholder(true)
                    } else if split {
                        let topic = choice ?? results.groups.first?.topics.first
                        HStack(alignment: .top, spacing: 0) {
                            browser(results, highlight: topic?.id, compact: false, narrow: narrow)
                                .frame(width: narrow ? max(184, proxy.size.width * 0.36)
                                                     : min(322, max(244, proxy.size.width * 0.34)))
                                .padding(.trailing, gap)
                            Color.hairline.frame(width: 1)
                            if let topic {
                                detail(topic, in: results.library)
                                    .padding(.leading, gap)
                            } else {
                                placeholder(false)
                            }
                        }
                    } else if let choice {
                        detail(choice, in: results.library)
                    } else {
                        browser(results, highlight: nil, compact: true)
                    }
                } else {
                    ProgressView("正在整理主题…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(Color.ink).tint(Color.leaf).disabled(busy)
        // Keep the editor and its Save/Cancel controls mounted even if a
        // debounced search was in flight when editing started.
        .task(id: book.editing == nil ? request : nil) {
            guard book.editing == nil, results?.request != request else { return }
            await refresh(request)
        }
        .alert(item: $pending) { request in
            Alert(
                title: Text(verbatim: request.title),
                message: Text(verbatim: request.message),
                primaryButton: .destructive(Text(request.action == .trash ? "移入回收站" : "仅移除标签")) {
                    apply(request)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func feedback(_ message: String, icon: String) -> some View {
        HStack {
            Label(message, systemImage: icon).font(.callout)
                .foregroundStyle(issue != nil ? Color.caution : .leaf)
            Spacer()
            ToolButton(icon: JournalIcon.close, label: "隐藏提示", size: 12) { notice = nil; issue = nil }
        }
        .padding(.horizontal, JournalStyle.Space.medium).padding(.vertical, 3)
        .background(issue != nil ? Color.cautionPanel : .selection,
                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
        .padding(.bottom, JournalStyle.Space.medium)
    }

    private func browser(_ results: Results, highlight: String?, compact: Bool, narrow: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            controls(results, narrow: narrow)
            if results.groups.isEmpty {
                if compact { placeholder(false) }
            } else {
                ScrollView {
                    LazyVStack(spacing: JournalStyle.Space.tight, pinnedViews: [.sectionHeaders]) {
                        ForEach(results.groups) { group in
                            Section {
                                if !results.grouped || !filter.collapsed.contains(group.id) || !filter.query.isEmpty {
                                    ForEach(group.topics) { topic in
                                        row(topic, group: group.id, active: highlight == topic.id)
                                    }
                                }
                            } header: {
                                if results.grouped { heading(group) }
                            }
                        }
                    }.scrollTargetLayout().padding(.bottom, JournalStyle.Space.medium).journalScrollContent()
                }
                // A result set can move the same name between different sections.
                // Rebuild the lazy sections together to avoid stale, disabled rows.
                .scrollPosition(id: $listPosition, anchor: results.grouped ? .center : .top)
                .id(results.request)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .disabled(book.editing != nil)
    }

    private func controls(_ results: Results, narrow: Bool) -> some View {
        VStack(spacing: JournalStyle.Space.small) {
            JournalSearchField(title: narrow ? "搜索主题" : "搜索标签或双链", text: $filter.query,
                               focused: $searchFocused, identifier: "topic-search")
                .help("按名称搜索，也可输入 #标签 或 [[双链]]")
            HStack(spacing: 0) {
                scopeButton("全部", scope: .all)
                scopeButton("标签", scope: .tags)
                scopeButton("双链", scope: .links)
            }
            .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))

            HStack(spacing: JournalStyle.Space.tight) {
                Text("\(results.byName.count) 个主题")
                    .font(JournalStyle.TypeStyle.caption).monospacedDigit().foregroundStyle(Color.quiet)
                    .lineLimit(1).padding(.leading, JournalStyle.Space.small)
                Spacer(minLength: 0)
                Menu {
                    Picker("排列方式", selection: $filter.order) {
                        Text("按频次").tag(TagLibrary.Order.frequency)
                        Text("按名称").tag(TagLibrary.Order.name)
                        Text("按层级").tag(TagLibrary.Order.hierarchy)
                    }.pickerStyle(.inline)
                    if results.grouped && filter.query.isEmpty {
                        Divider()
                        Button("展开所有分组") { filter.collapsed.removeAll() }
                            .disabled(filter.collapsed.isEmpty)
                        Button("折叠所有分组") { filter.collapsed = Set(results.groups.map(\.id)) }
                    }
                } label: {
                    JournalMenuLabel(title: filter.label)
                }.quietMenu().fixedSize().accessibilityLabel("排列方式，\(filter.label)")
                    .accessibilityIdentifier("topic-order").help("排列方式")
            }
        }
        .padding(.bottom, JournalStyle.Space.tight)
    }

    private func scopeButton(_ title: String, scope: TagLibrary.Scope) -> some View {
        let active = filter.scope == scope
        return Button {
            filter.scope = scope
        } label: {
            Text(title).lineLimit(1).font(JournalStyle.TypeStyle.label)
                .foregroundStyle(active ? Color.leaf : .quiet)
                .frame(maxWidth: .infinity, minHeight: JournalStyle.rowHeight)
        }
        .buttonStyle(JournalActionStyle(selected: active))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func placeholder(_ empty: Bool) -> some View {
        GeometryReader { proxy in
            ScrollView {
                Group {
                    if empty {
                        JournalPageEmpty(title: "还没有主题", detail: "在日记中写下 #旅行/京都 或 [[京都]]，就能在这里找到相关记录。",
                                         icon: JournalIcon.tag)
                    } else {
                        JournalPageEmpty(title: "没有匹配的主题", detail: "试试更短的关键词，或清除筛选条件。",
                                         icon: JournalIcon.search, actionTitle: "显示全部") {
                            filter.query = ""
                            filter.scope = .all
                        }
                    }
                }
                .frame(minHeight: proxy.size.height)
                .journalScrollContent()
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private func heading(_ group: TagLibrary.Group) -> some View {
        let name = group.id.isEmpty ? "其他主题" : group.id
        let folded = filter.collapsed.contains(group.id)
        let label = HStack(spacing: JournalStyle.Space.small) {
            Image(systemName: filter.query.isEmpty ? (folded ? JournalIcon.forward : JournalIcon.expand) : JournalIcon.folder)
                .font(JournalStyle.menuChevron).frame(width: 16)
            Text(verbatim: name).lineLimit(1).fontWeight(.semibold)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(group.topics.count) 项").font(JournalStyle.TypeStyle.caption).monospacedDigit().fixedSize()
        }
        .foregroundStyle(Color.quiet).font(JournalStyle.TypeStyle.label)
        .padding(.horizontal, JournalStyle.Space.small)
        .frame(minHeight: JournalStyle.rowHeight)
        return Group {
            if filter.query.isEmpty {
                Button {
                    if folded { filter.collapsed.remove(group.id) } else { filter.collapsed.insert(group.id) }
                } label: { label }
                .buttonStyle(JournalActionStyle())
                .accessibilityValue(folded ? "已折叠" : "已展开")
            } else {
                label.accessibilityElement(children: .ignore).accessibilityAddTraits(.isHeader)
            }
        }
        .accessibilityLabel("\(name)，\(group.topics.count) 个主题")
        .help(name)
        .background(Color.canvas)
    }

    private func row(_ topic: TagLibrary.Topic, group: String, active: Bool) -> some View {
        let child = !group.isEmpty && topic.id != group && topic.id != group + "/"
        let showLink = topic.tagged == 0 || (topic.linked > 0 && filter.scope == .links)
        let name = child ? String(topic.id.dropFirst(group.count + 1)) : topic.id
        return Button {
            searchFocused = false
            issue = nil
            notice = nil
            selected = topic.id
        } label: {
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: showLink ? JournalIcon.link : JournalIcon.tag)
                    .font(JournalStyle.TypeStyle.label)
                    .foregroundStyle(active ? Color.leaf : .quiet).frame(width: 16)
                Text(verbatim: name).font(active ? JournalStyle.TypeStyle.action : JournalStyle.TypeStyle.body)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(active ? Color.leaf : .ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(topic.count)").monospacedDigit().font(JournalStyle.TypeStyle.count)
                    .foregroundStyle(active ? Color.leaf : .quiet).fixedSize()
            }
            .padding(.leading, child ? JournalStyle.Space.regular : JournalStyle.Space.small)
            .padding(.trailing, JournalStyle.Space.medium)
            .frame(minHeight: JournalStyle.rowHeight)
        }
        .buttonStyle(JournalActionStyle(selected: active, radius: JournalStyle.Radius.row))
        .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
        .accessibilityIdentifier("topic-manage-\(topic.id)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(topic.id) · \(topic.count) 条记录")
        .disabled(results?.request != request)
    }

    private func detail(_ topic: TagLibrary.Topic, in library: TagLibrary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            summary(topic, library: library)
                .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
                .frame(maxWidth: JournalStyle.readingWidth)
                .frame(maxWidth: .infinity)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                        ForEach(library.records(for: topic.id)) { item in
                            EntryRow(entry: item, expanded: topic.count == 1) { name in
                                follow(name, from: topic.id)
                            }
                            .disabled(book.editing == nil && results?.request != request)
                        }
                    }
                    .frame(maxWidth: JournalStyle.readingWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, JournalStyle.Space.small)
                    .journalScrollContent()
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: book.editing) { _, editing in
                    guard let editing else { return }
                    // Pin the automatic first selection through window resizing.
                    selected = topic.id
                    scroller.scrollTo(editing, anchor: .center)
                }
            }
        }
        .id(topic.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func follow(_ name: String, from current: String) {
        guard name != current, book.canNavigate, let results else { return }
        if results.byName[name] == nil {
            filter.query = ""
            filter.scope = .all
        }
        searchFocused = false
        filter.collapsed.remove(String(name.prefix { $0 != "/" }))
        if !name.contains("/") { filter.collapsed.remove("") }
        selected = name
        listPosition = name
    }

    private func summary(_ topic: TagLibrary.Topic, library: TagLibrary) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            HStack(alignment: .top, spacing: JournalStyle.Space.small) {
                Text(verbatim: topic.id).font(JournalStyle.TypeStyle.sheetTitle)
                    .textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    .lineLimit(2).truncationMode(.middle).help(topic.id)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: JournalStyle.tool, alignment: .leading)
                actions(topic, library: library)
            }
            HStack(spacing: JournalStyle.Space.tight) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: JournalStyle.Space.medium) {
                        Text("\(topic.count) 条记录")
                        if topic.tagged > 0 && topic.linked > 0 {
                            Label("标签 \(topic.tagged)", systemImage: JournalIcon.tag)
                            Label("双链 \(topic.linked)", systemImage: JournalIcon.link)
                        } else if topic.tagged > 0 {
                            Label("标签", systemImage: JournalIcon.tag)
                        } else {
                            Label("双链", systemImage: JournalIcon.link)
                        }
                    }.fixedSize()
                    Text("\(topic.count) 条记录")
                }
                .font(JournalStyle.TypeStyle.label).monospacedDigit().foregroundStyle(Color.quiet)
                .help("共 \(topic.count) 条记录，含标签 \(topic.tagged) 条、双链 \(topic.linked) 条，同一条只计一次")
                Spacer(minLength: 0)
                Button {
                    selected = topic.id
                    searchFocused = false
                    book.openGraph(for: topic.id)
                } label: {
                    Label("查看图谱", systemImage: JournalIcon.graph)
                        .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                }
                .buttonStyle(JournalActionStyle()).fixedSize()
                .accessibilityIdentifier("topic-graph")
                .disabled(!book.canNavigate || results?.request != request)
                .help("在知识图谱中查看「\(topic.id)」的关联")
            }
        }
        .padding(.leading, JournalStyle.Space.regular)
        .padding(.trailing, JournalStyle.Space.small)
        .padding(.bottom, JournalStyle.Space.small)
    }

    private func actions(_ topic: TagLibrary.Topic, library: TagLibrary) -> some View {
        Menu {
            Button("复制双链", systemImage: JournalIcon.copy) {
                Clipboard.copy("[[\(topic.id)]]")
            }
            if topic.tagged > 0 {
                Button("复制标签", systemImage: JournalIcon.tag) { Clipboard.copy("#\(topic.id)") }
            }
            Divider()
            if topic.tagged > 0 {
                Button("仅移除标签", systemImage: JournalIcon.removeTag) {
                    pending = Confirmation(action: .removeTag, topic: topic, library: library)
                }.accessibilityIdentifier("topic-remove").disabled(changesUnavailable)
            }
            Button("将关联记录移入回收站", systemImage: JournalIcon.trash, role: .destructive) {
                pending = Confirmation(action: .trash, topic: topic, library: library)
            }.accessibilityIdentifier("topic-trash").disabled(changesUnavailable)
        } label: {
            JournalMenuIcon(icon: JournalIcon.more)
        }
        .quietMenu().fixedSize()
        .accessibilityLabel("更多主题操作")
        .accessibilityIdentifier("topic-actions")
        .help(changesUnavailable ? "复制主题，暂时无法批量管理" : "复制主题或批量管理关联记录")
    }

    private func refresh(_ state: Request) async {
        if !state.filter.query.isEmpty {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        }
        let cache = results?.request.revision == state.revision ? results?.library : nil
        let entries = book.entries
        let result = await Task.detached(priority: .userInitiated) {
            Results(library: cache ?? TagLibrary(entries: entries), request: state)
        }.value
        guard !Task.isCancelled, book.editing == nil, request == state else { return }
        if let selected, result.byName[selected] == nil { self.selected = nil }
        if let results, results.request.filter != state.filter {
            // A sorted list can move the active row far from its old position.
            listPosition = selected
        }
        results = result
    }

    private func apply(_ request: Confirmation) {
        guard !busy else { return }
        busy = true
        notice = nil
        issue = nil
        let base = book.entries
        Task {
            defer { busy = false }
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try request.library.applying(request.action, to: request.topic.id, current: base)
                }.value
                try await book.applyBatch(updated, replacing: base)
                notice = request.action == .trash ? "已将 \(request.topic.count) 条记录移入回收站" :
                    "已从 \(request.topic.tagged) 条记录中移除标签"
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}
