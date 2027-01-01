import SwiftUI
import JournalCore

/// Suggestions stay in memory. Only Save appends to the original record.
struct OrganizePanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let entry: JournalEntry
    @State private var ideas: JournalSuggestions?
    @State private var existing = Set<String>()
    @State private var selected = [String]()
    @State private var showingInsights = false
    @State private var outline: JournalEntry?
    @State private var expanded = false
    @State private var relatedOpen = false
    @State private var topic = ""
    @State private var next = ""
    @State private var issue: String?
    @State private var stale = false
    @State private var discarding = false
    private enum Field { case topic, next }
    @FocusState private var field: Field?

    private var target: String {
        let name = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("[["), name.hasSuffix("]]") {
            return name.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    private var task: String {
        let text = next.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "- [ ]" { return "" }
        return text.hasPrefix("- [ ] ") ? text.dropFirst(6).trimmingCharacters(in: .whitespaces) : text
    }

    private var topicIssue: String? {
        guard !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if target.isEmpty || target.contains(where: { "[]|".contains($0) || $0.isNewline }) || target.count > 80 {
            return "请输入 1 到 80 个字的主题名，不含方括号、竖线或换行。"
        }
        if existing.contains(target) { return "这条记录已关联该主题。" }
        if selected.contains(target) { return "已选同名标签，请保留其中一个。" }
        return nil
    }

    private var hasChanges: Bool { !selected.isEmpty || !topic.isEmpty || !next.isEmpty }

    private var canSave: Bool {
        ideas != nil && !stale && topicIssue == nil && (!selected.isEmpty || !target.isEmpty || !task.isEmpty)
            && !book.readOnly && !book.savingBatch && !book.importing && !book.syncing
    }

    var body: some View {
        VStack(spacing: 0) {
            JournalSheetHeader(title: "整理这条记录") {
                if hasChanges { discarding = true } else { dismiss() }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.medium)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                        source
                        if let ideas {
                            let tags = ideas.tags.filter { !existing.contains($0) }
                            if !tags.isEmpty { suggestedTags(tags) }
                            fields
                            Label(ideas.tip, systemImage: JournalIcon.idea)
                                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            if !ideas.related.isEmpty { related(ideas.related, scroller: scroller) }
                        } else {
                            ProgressView("正在本机查找建议…").controlSize(.small)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .padding(.bottom, JournalStyle.Space.regular)
                    .journalScrollContent()
                }
                .scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.basedOnSize)
                .onChange(of: relatedOpen) {
                    if relatedOpen { scroller.scrollTo("related", anchor: .top) }
                }
            }
            Divider()
            footer
        }
        .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.ink).tint(Color.leaf)
        .sheetSize(500, 594)
        .sheet(item: $outline) { LongRecordPanel(entry: $0) }
        .sheet(isPresented: $showingInsights) { InsightPanel(entry: entry) }
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("丢弃未保存的整理内容？", isPresented: $discarding, titleVisibility: .visible) {
            Button("丢弃并关闭", role: .destructive) { dismiss() }
        }
        .task {
            guard ideas == nil else { return }
            let all = book.entries
            let current = entry
            let work = Task.detached(priority: .userInitiated) {
                (JournalSuggestions(text: current.text, entries: all, excluding: current.id), Set(current.linkedTopics))
            }
            let result = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            existing = result.1
            ideas = result.0
        }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            Button { expanded.toggle() } label: {
                HStack(spacing: JournalStyle.Space.small) {
                    Text(verbatim: entry.day).monospacedDigit().foregroundStyle(Color.quiet)
                    Spacer(minLength: 0)
                    Text(expanded ? "收起原文" : "查看原文")
                    Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
            }
            .buttonStyle(JournalActionStyle()).accessibilityIdentifier("organize.original")
            if expanded, !entry.media.isEmpty { JournalMediaView(media: entry.media) }
            if !entry.text.isEmpty || !expanded {
                Text(verbatim: expanded ? entry.text : entry.readingExcerpt())
                    .lineLimit(expanded ? nil : 2).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, JournalStyle.Space.small)
            }
            if !entry.text.isEmpty {
                HStack(spacing: JournalStyle.Space.tight) {
                    Button { outline = entry } label: {
                        Label("AI 整理", systemImage: JournalIcon.organizeAI)
                    }
                    .help("从完整原文提炼摘要与分节要点")
                    Button { showingInsights = true } label: {
                        Label("关联洞察", systemImage: JournalIcon.insights)
                    }
                    .help("选择相关记录，分析它们之间的联系")
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        Text("发送前可预览").font(JournalStyle.TypeStyle.caption)
                            .foregroundStyle(Color.quiet).fixedSize().padding(.trailing, JournalStyle.Space.small)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                .buttonStyle(JournalActionStyle())
                .labelStyle(OrganizeActionLabel())
            }
        }
        .padding(JournalStyle.Space.small)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
    }

    private func suggestedTags(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text("建议标签").font(JournalStyle.TypeStyle.action).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: JournalStyle.Space.small) { tags(names) }.fixedSize()
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) { tags(names) }
            }
        }
    }

    private func tags(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            let chosen = selected.contains(name)
            Button {
                if chosen { selected.removeAll { $0 == name } }
                else { selected.append(name) }
            } label: {
                HStack(spacing: JournalStyle.Space.tight) {
                    Image(systemName: chosen ? JournalIcon.success : JournalIcon.add)
                        .frame(width: 15)
                    Text(verbatim: "#" + name).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, JournalStyle.Space.small)
                .frame(minHeight: JournalStyle.actionHeight)
                .foregroundStyle(chosen ? Color.leaf : .ink)
            }
            .buttonStyle(JournalActionStyle(selected: chosen))
            .paperSurface(radius: JournalStyle.Radius.tool)
            .accessibilityLabel("#" + name).accessibilityAddTraits(chosen ? .isSelected : [])
            .help((chosen ? "取消选择 #" : "添加 #") + name)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text("关联主题").font(JournalStyle.TypeStyle.action)
            TextField("关联主题", text: $topic, prompt: Text("例如，城市观察").foregroundColor(.hint))
                .focused($field, equals: .topic).journalField(focused: field == .topic)
                .submitLabel(.next).onSubmit { field = .next }.id(Field.topic)
            if let topicIssue {
                Text(topicIssue).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.caution)
            }
            Text("下一步").font(JournalStyle.TypeStyle.action).padding(.top, JournalStyle.Space.tight)
            TextField("下一步", text: $next, prompt: Text("写下具体动作，生成一条待办").foregroundColor(.hint))
                .focused($field, equals: .next).journalField(focused: field == .next)
                .submitLabel(.done).onSubmit { field = nil }
        }
    }

    private func related(_ entries: [JournalEntry], scroller: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Button { field = nil; relatedOpen.toggle() } label: {
                HStack(spacing: JournalStyle.Space.small) {
                    Label("相关记录", systemImage: JournalIcon.reference)
                    JournalCount(value: entries.count)
                    Spacer()
                    Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                        .rotationEffect(.degrees(relatedOpen ? 180 : 0))
                }
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
            }
            .buttonStyle(JournalActionStyle()).accessibilityIdentifier("organize.related").id("related")
            if relatedOpen {
                ForEach(entries) { item in
                    let links = item.linkedTopics.filter { !existing.contains($0) && $0.count <= 80 }
                    VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                        HStack {
                            Text(verbatim: item.day).monospacedDigit().foregroundStyle(Color.quiet)
                            Spacer()
                            if !links.isEmpty {
                                Menu {
                                    ForEach(links, id: \.self) { name in
                                        Button(name) {
                                            field = nil
                                            topic = name
                                            scroller.scrollTo(Field.topic, anchor: .center)
                                        }
                                    }
                                } label: {
                                    JournalMenuLabel(title: "采用主题", icon: JournalIcon.link)
                                }
                                .quietMenu()
                            }
                        }
                        Text(verbatim: item.readingExcerpt()).lineLimit(3).lineSpacing(3)
                    }
                    .padding(JournalStyle.Space.medium).paperSurface()
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: JournalStyle.Space.medium) {
            VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                if let issue {
                    Text(issue).foregroundStyle(Color.caution)
                } else if book.readOnly {
                    Text("日记处于只读状态，暂时无法保存。").foregroundStyle(Color.caution)
                } else if book.importing || book.savingBatch || book.syncing {
                    Text("正在更新日记，请稍后保存。").foregroundStyle(Color.quiet)
                } else if !addition.isEmpty && topicIssue == nil {
                    Text("将追加到原文末尾").foregroundStyle(Color.quiet)
                    Text(verbatim: addition).lineLimit(2).foregroundStyle(Color.leaf)
                        .accessibilityIdentifier("organize.preview")
                } else {
                    Text("选择标签、关联主题或添加待办").foregroundStyle(Color.quiet)
                }
            }
            .font(JournalStyle.TypeStyle.label).frame(maxWidth: .infinity, alignment: .leading)
            if stale {
                Button("复制整理内容") {
                    Clipboard.copy(addition)
                    issue = "已复制，可粘贴到新的记录。"
                }
                .buttonStyle(JournalButton(primary: false)).fixedSize()
            } else {
                Button("保存") { apply() }.buttonStyle(JournalButton()).disabled(!canSave)
            }
        }
        .frame(minHeight: 52)
        .padding(.horizontal, JournalStyle.sheetInset)
        .padding(.vertical, JournalStyle.Space.regular)
    }

    private var addition: String {
        var labels = selected.map { "#" + $0 }
        if !target.isEmpty { labels.append("[[" + target + "]]") }
        return [labels.joined(separator: "  "), task.isEmpty ? "" : "- [ ] " + task]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func apply() {
        guard canSave else { return }
        guard book.refreshFiles() else {
            issue = book.problem ?? "暂时无法核对原文，请稍后重试。"
            book.problem = nil
            return
        }
        guard let current = book.referenceTarget(entry.id), current.day == entry.day,
              current.text.utf8.elementsEqual(entry.text.utf8) else {
            stale = true
            issue = "记录已更新或移除，请关闭后重新整理。"
            return
        }
        let suffix = addition
        if book.change(entry.id, { note in
            if !note.text.isEmpty { note.text += "\n\n" }
            note.text += suffix
        }) {
            book.message = "整理内容已追加到原文末尾"
            dismiss()
        } else {
            issue = book.problem ?? "无法保存，请稍后重试。"
            book.problem = nil
        }
    }
}

private struct OrganizeActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: JournalStyle.Space.tight) {
            configuration.icon
            configuration.title
        }
        .fixedSize().padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
    }
}
