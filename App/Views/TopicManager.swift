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
    /// selection by name, so changed notes refresh the preview and both counts.
    private struct Results: Sendable {
        let revision: Int
        let library: TagLibrary
        let groups: [TagLibrary.Group]
        let byName: [String: TagLibrary.Topic]

        init(library: TagLibrary, request: Request) {
            revision = request.revision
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
        book.readOnly || book.savingBatch || book.syncing || book.importing || book.editing != nil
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
                let split = proxy.size.width >= JournalStyle.topicSplit
                if let results {
                    let choice = selected.flatMap { results.byName[$0] }
                    if results.library.topics.isEmpty {
                        placeholder(true)
                    } else if split {
                        let topic = choice ?? results.groups.first?.topics.first
                        HStack(alignment: .top, spacing: 0) {
                            browser(results, highlight: topic?.id, compact: false)
                                .frame(width: min(390, max(268, proxy.size.width * 0.38)))
                                .padding(.trailing, 20)
                            Color.hairline.frame(width: 1)
                            if let topic {
                                detail(topic, in: results.library)
                                    .padding(.leading, JournalStyle.Space.large)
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
        .task(id: request) { await refresh(request) }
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
            Label(message, systemImage: icon).font(.callout).foregroundStyle(Color.leaf)
            Spacer()
            ToolButton(icon: JournalIcon.close, label: "隐藏提示", size: 12) { notice = nil; issue = nil }
        }
        .padding(.horizontal, JournalStyle.Space.medium).padding(.vertical, 3)
        .background(Color.selection, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
        .padding(.bottom, JournalStyle.Space.medium)
    }

    private func browser(_ results: Results, highlight: String?, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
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
                .scrollDismissesKeyboard(.interactively)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: JournalIcon.search).foregroundStyle(Color.quiet)
                TextField("搜索标签或双链", text: $filter.query)
                    .textFieldStyle(.plain).font(.system(size: 15))
                    .focused($searchFocused).accessibilityIdentifier("topic-search")
                if !filter.query.isEmpty {
                    ToolButton(icon: JournalIcon.clear, label: "清除搜索", size: 14) { filter.query = "" }
                }
            }
            .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: 42)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
            .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.button).strokeBorder(searchFocused ? Color.leaf : .hairline))
            HStack(spacing: JournalStyle.Space.small) {
                Picker("类型", selection: $filter.scope) {
                    Text("全部").tag(TagLibrary.Scope.all)
                    Text("标签").tag(TagLibrary.Scope.tags)
                    Text("双链").tag(TagLibrary.Scope.links)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 214, alignment: .leading)
                Spacer(minLength: 0)
                Menu {
                    Picker("排列方式", selection: $filter.order) {
                        Text("按频次").tag(TagLibrary.Order.frequency)
                        Text("按名称").tag(TagLibrary.Order.name)
                        Text("按层级").tag(TagLibrary.Order.hierarchy)
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 5) {
                        Text(filter.label)
                        Image(systemName: JournalIcon.expand).font(.caption2.weight(.semibold))
                    }
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                    .fixedSize().frame(minHeight: 36)
                }.quietMenu().accessibilityIdentifier("topic-order")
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
        Button {
            if !collapsed.insert(group.id).inserted { collapsed.remove(group.id) }
        } label: {
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: collapsed.contains(group.id) && filter.query.isEmpty ? JournalIcon.forward : JournalIcon.expand)
                    .font(.caption.bold()).frame(width: 12)
                Image(systemName: JournalIcon.folder)
                Text(verbatim: group.id.isEmpty ? "其他主题" : group.id).lineLimit(1).fontWeight(.medium)
                Spacer()
                Text("\(group.topics.count) 个主题").font(.caption)
            }.foregroundStyle(Color.quiet).font(.system(size: 13))
                .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: 38).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!filter.query.isEmpty).padding(.top, 5)
    }

    private func row(_ topic: TagLibrary.Topic, active: Bool) -> some View {
        Button {
            searchFocused = false
            issue = nil
            notice = nil
            selected = topic.id
        } label: {
            HStack(spacing: 11) {
                Image(systemName: topic.tagged > 0 ? JournalIcon.tag : JournalIcon.link)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.leaf).frame(width: 19)
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    HStack(spacing: 6) {
                        Text(verbatim: topic.id).font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        if topic.linked > 0 && topic.tagged > 0 {
                            Image(systemName: JournalIcon.link).font(.caption).foregroundStyle(Color.quiet)
                        }
                    }
                    Text(verbatim: topic.preview).font(.system(size: 13)).lineLimit(1)
                        .foregroundStyle(Color.quiet)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("\(topic.count)").font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(active ? Color.leaf : .quiet)
                    .padding(.horizontal, 7).frame(minWidth: 25, minHeight: 23)
                    .background(active ? Color.paper : .panel, in: Capsule())
            }.padding(.vertical, JournalStyle.Space.medium).padding(.horizontal, JournalStyle.Space.medium).contentShape(Rectangle())
        }
        .buttonStyle(TopicRowStyle(active: active))
        .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
        .accessibilityIdentifier("topic-manage-\(topic.id)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private struct TopicRowStyle: ButtonStyle {
        let active: Bool
        @State private var hovering = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background {
                    if active || hovering || configuration.isPressed {
                        RoundedRectangle(cornerRadius: JournalStyle.Radius.button)
                            .fill(active || configuration.isPressed ? Color.selection : .panel)
                    }
                }
                .onHover { hovering = $0 }
        }
    }

    private func detail(_ topic: TagLibrary.Topic, in library: TagLibrary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                summary(topic)
                previews(library.recent(topic.id, limit: 4))
                actions(topic, library: library)
            }
            .padding(.bottom, 20)
            .journalScrollContent()
        }.id(topic.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func summary(_ topic: TagLibrary.Topic) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            HStack(spacing: 10) {
                Image(systemName: topic.tagged > 0 ? JournalIcon.tag : JournalIcon.link)
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(Color.leaf)
                    .frame(width: 40, height: 40).background(Color.selection, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                Text(verbatim: topic.id).font(JournalStyle.TypeStyle.heading).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    guard book.editing == nil else { issue = "请先保存或取消正在编辑的记录。"; return }
                    book.select(.topic(topic.id))
                } label: {
                    HStack(spacing: 5) {
                        Text("查看记录")
                        Image(systemName: JournalIcon.viewRecords).font(.caption.bold())
                    }
                }
                .buttonStyle(JournalButton(primary: false)).fixedSize()
                .accessibilityIdentifier("topic-open-\(topic.id)")
            }
            HStack(spacing: JournalStyle.Space.medium) {
                Text("\(topic.count) 条记录").fontWeight(.medium).foregroundStyle(Color.ink)
                if topic.tagged > 0 { Label("标签 \(topic.tagged) 条", systemImage: JournalIcon.tag) }
                if topic.linked > 0 { Label("双链 \(topic.linked) 条", systemImage: JournalIcon.link) }
            }
            .font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet)
        }
    }

    private func previews(_ entries: [JournalEntry]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("最近关联").font(.system(size: 15, weight: .semibold)).padding(.bottom, JournalStyle.Space.tight)
            ForEach(entries) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Text(verbatim: item.day).monospacedDigit()
                        if let mood = item.mood { Text(verbatim: mood) }
                        if item.isStarred { Image(systemName: JournalIcon.starred).foregroundStyle(Color.honey) }
                    }.font(.caption).foregroundStyle(Color.quiet)
                    Text(verbatim: String(item.text.prefix(140))).lineLimit(2).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(JournalStyle.TypeStyle.body).padding(.vertical, JournalStyle.Space.medium)
                if item.id != entries.last?.id { Color.hairline.frame(height: 1) }
            }
        }
    }

    private func actions(_ topic: TagLibrary.Topic, library: TagLibrary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("批量管理").font(.system(size: 15, weight: .semibold))
            VStack(spacing: 0) {
                if topic.tagged > 0 {
                    operation("仅移除标签", icon: JournalIcon.removeTag,
                              caption: "从 \(topic.tagged) 条记录中移除标签，保留正文、子标签和双链。") {
                        pending = Confirmation(action: .removeTag, topic: topic, library: library)
                    }.accessibilityIdentifier("topic-remove")
                    Color.hairline.frame(height: 1)
                }
                operation("将关联记录移入回收站", icon: JournalIcon.trash,
                          caption: "移动全部 \(topic.count) 条关联记录，可在回收站恢复。") {
                    pending = Confirmation(action: .trash, topic: topic, library: library)
                }.accessibilityIdentifier("topic-trash")
            }
            .padding(.horizontal, 14).background(Color.paper, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.hairline))
            if changesUnavailable && !busy {
                Text(book.readOnly ? "日记库为只读，暂时无法修改。" : "请等当前编辑、导入或同步结束后再试。")
                    .foregroundStyle(Color.quiet).font(.footnote)
            }
        }
    }

    private func operation(_ label: String, icon: String, caption: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 22)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: label).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                    Text(verbatim: caption).font(.footnote)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: JournalIcon.forward).font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.quiet).padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityHint(caption)
            .disabled(changesUnavailable)
    }

    private func refresh(_ state: Request) async {
        if !state.filter.query.isEmpty {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        }
        let cache = results?.revision == state.revision ? results?.library : nil
        let entries = book.entries
        let result = await Task.detached(priority: .userInitiated) {
            Results(library: cache ?? TagLibrary(entries: entries), request: state)
        }.value
        guard !Task.isCancelled, request == state else { return }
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
