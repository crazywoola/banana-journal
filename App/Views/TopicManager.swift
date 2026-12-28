import SwiftUI
import JournalCore

struct TopicManager: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searchFocused: Bool
    @Binding var filter: Filter
    @State private var results: Results?
    @State private var collapsed = Set<String>()
    @Binding var selected: String?
    @Binding var listPosition: String?
    @State private var pending: Confirmation?
    @State private var busy = false
    @State private var notice: String?
    @State private var issue: String?

    struct Filter: Equatable, Sendable {
        var query = ""
        var scope = TagLibrary.Scope.all
        var order = TagLibrary.Order.frequency

        var label: String {
            switch order {
            case .frequency: "按频次"
            case .name: "按名称"
            case .hierarchy: "按层级"
            }
        }
    }

    private struct Request: Equatable, Sendable {
        let revision: Int
        let filter: Filter
    }

    private var request: Request { Request(revision: book.libraryRevision, filter: filter) }

    /// Filtering and all text processing happen off the main actor. Keep the
    /// selection by name, so changes refresh the rows and both counts together.
    private struct Results: Sendable {
        let request: Request
        let library: TagLibrary
        let groups: [TagLibrary.Group]
        let byName: [String: TagLibrary.Topic]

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
            controls(narrow: narrow)
            if results.groups.isEmpty {
                if compact { placeholder(false) }
            } else {
                ScrollView {
                    LazyVStack(spacing: JournalStyle.Space.tight) {
                        ForEach(results.groups) { group in
                            let grouped = !group.id.isEmpty || results.groups.count > 1
                            if grouped { heading(group) }
                            if !grouped || !collapsed.contains(group.id) || !filter.query.isEmpty {
                                ForEach(group.topics) { topic in
                                    row(topic, active: highlight == topic.id)
                                }
                            }
                        }
                    }.scrollTargetLayout().padding(.bottom, JournalStyle.Space.medium).journalScrollContent()
                }
                .scrollPosition(id: $listPosition, anchor: .top)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .disabled(book.editing != nil)
    }

    private func controls(narrow: Bool) -> some View {
        VStack(spacing: 10) {
            JournalSearchField(title: "搜索标签或双链", text: $filter.query, focused: $searchFocused,
                               identifier: "topic-search")
            HStack(spacing: 0) {
                Picker("类型", selection: $filter.scope) {
                    Text("全部").tag(TagLibrary.Scope.all)
                    Text("标签").tag(TagLibrary.Scope.tags)
                    Text("双链").tag(TagLibrary.Scope.links)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 214, alignment: .leading)
                Spacer(minLength: narrow ? JournalStyle.Space.tight : JournalStyle.Space.small)
                Menu {
                    Picker("排列方式", selection: $filter.order) {
                        Text("按频次").tag(TagLibrary.Order.frequency)
                        Text("按名称").tag(TagLibrary.Order.name)
                        Text("按层级").tag(TagLibrary.Order.hierarchy)
                    }.pickerStyle(.inline)
                } label: {
                    if narrow {
                        JournalMenuIcon(icon: JournalIcon.filter)
                    } else {
                        JournalMenuLabel(title: filter.label)
                    }
                }.quietMenu().fixedSize().accessibilityLabel("排列方式，\(filter.label)")
                    .accessibilityIdentifier("topic-order").help("排列方式")
            }
        }.padding(.bottom, 10)
    }

    private func placeholder(_ empty: Bool) -> some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Image(systemName: empty ? JournalIcon.tag : JournalIcon.search)
                .font(.system(size: 24, weight: .medium)).foregroundStyle(Color.leaf)
                .frame(width: 56, height: 56).background(Color.selection, in: Circle())
            Text(empty ? "还没有主题" : "没有匹配的主题").font(.headline)
            if empty {
                Text("在日记里写下 #项目/旅行 或 [[旅行清单]]，就能在这里找到相关记录。")
                    .font(.callout).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            } else {
                Button("显示全部") { filter.query = ""; filter.scope = .all }
                    .buttonStyle(JournalButton(primary: false))
            }
        }.padding(.horizontal, JournalStyle.Space.regular).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heading(_ group: TagLibrary.Group) -> some View {
        let name = group.id.isEmpty ? "其他主题" : group.id
        let folded = collapsed.contains(group.id)
        let label = HStack(spacing: JournalStyle.Space.small) {
            if filter.query.isEmpty {
                Image(systemName: folded ? JournalIcon.forward : JournalIcon.expand)
                    .font(.caption.bold()).frame(width: 12)
            }
            Image(systemName: JournalIcon.folder)
            Text(verbatim: name).lineLimit(1).fontWeight(.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(group.topics.count) 个主题").font(.caption).monospacedDigit().fixedSize()
        }
        .foregroundStyle(Color.quiet).font(.system(size: 13))
        .padding(.horizontal, JournalStyle.Space.small)
        .frame(minHeight: max(38, JournalStyle.rowHeight))
        return Group {
            if filter.query.isEmpty {
                Button {
                    if !collapsed.insert(group.id).inserted { collapsed.remove(group.id) }
                } label: { label }
                .buttonStyle(JournalActionStyle())
                .accessibilityValue(folded ? "已折叠" : "已展开")
            } else {
                label.accessibilityElement(children: .ignore).accessibilityAddTraits(.isHeader)
            }
        }
        .accessibilityLabel("\(name)，\(group.topics.count) 个主题")
        .help(name)
        .padding(.top, JournalStyle.Space.tight)
    }

    private func row(_ topic: TagLibrary.Topic, active: Bool) -> some View {
        Button {
            searchFocused = false
            issue = nil
            notice = nil
            selected = topic.id
        } label: {
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: topic.tagged > 0 ? JournalIcon.tag : JournalIcon.link)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.leaf).frame(width: 19)
                Text(verbatim: topic.id)
                    .font(.system(size: 15, weight: active ? .semibold : .regular))
                    .multilineTextAlignment(.leading).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if topic.linked > 0 && topic.tagged > 0 {
                    Image(systemName: JournalIcon.link).font(.caption).foregroundStyle(Color.quiet)
                }
                JournalCount(value: topic.count, active: active).fixedSize()
            }
            .padding(.vertical, JournalStyle.Space.small)
            .padding(.horizontal, JournalStyle.Space.medium)
            .frame(minHeight: 44)
        }
        .buttonStyle(JournalActionStyle(selected: active, radius: JournalStyle.Radius.row))
        .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
        .accessibilityIdentifier("topic-manage-\(topic.id)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(topic.id)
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
        collapsed.removeAll()
        selected = name
        listPosition = name
    }

    private func summary(_ topic: TagLibrary.Topic, library: TagLibrary) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack(alignment: .top, spacing: JournalStyle.Space.small) {
                Image(systemName: topic.tagged > 0 ? JournalIcon.tag : JournalIcon.link)
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(Color.leaf)
                    .frame(width: 34, height: 34)
                    .background(Color.selection, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
                Text(verbatim: topic.id).font(JournalStyle.TypeStyle.sheetTitle)
                    .textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    .lineLimit(3).help(topic.id)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                actions(topic, library: library)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: JournalStyle.Space.medium) { counts(topic) }.fixedSize()
                HStack(spacing: JournalStyle.Space.small) { counts(topic) }
            }
            .font(JournalStyle.TypeStyle.label).monospacedDigit().foregroundStyle(Color.quiet)
        }
        .padding(.horizontal, JournalStyle.Space.medium)
        .padding(.bottom, JournalStyle.Space.medium)
    }

    @ViewBuilder private func counts(_ topic: TagLibrary.Topic) -> some View {
        Text("\(topic.count) 条记录").fontWeight(.medium).foregroundStyle(Color.ink)
        if topic.tagged > 0 { Label("标签 \(topic.tagged) 条", systemImage: JournalIcon.tag) }
        if topic.linked > 0 { Label("双链 \(topic.linked) 条", systemImage: JournalIcon.link) }
    }

    private func actions(_ topic: TagLibrary.Topic, library: TagLibrary) -> some View {
        Menu {
            if topic.tagged > 0 {
                Button("仅移除标签", systemImage: JournalIcon.removeTag) {
                    pending = Confirmation(action: .removeTag, topic: topic, library: library)
                }.accessibilityIdentifier("topic-remove")
            }
            Button("将关联记录移入回收站", systemImage: JournalIcon.trash, role: .destructive) {
                pending = Confirmation(action: .trash, topic: topic, library: library)
            }.accessibilityIdentifier("topic-trash")
        } label: {
            JournalMenuLabel(title: "批量管理")
        }
        .quietMenu().fixedSize()
        .accessibilityIdentifier("topic-actions")
        .disabled(changesUnavailable)
        .help(changesUnavailable ? "只读、编辑或同步期间无法批量管理" : "批量管理关联记录")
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
