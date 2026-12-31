import SwiftUI
import JournalCore

/// Suggestions stay in memory. Nothing is added to a note until the user accepts it.
struct OrganizePanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let entry: JournalEntry
    @State private var ideas: JournalSuggestions?
    @State private var selected = [String]()
    @State private var showingInsights = false
    @State private var outline: JournalEntry?
    @State private var topic = ""
    @State private var next = ""
    @State private var issue = ""
    private enum Field { case topic, next }
    @FocusState private var field: Field?

    private var target: String {
        topic.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var task: String { next.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validTopic: Bool {
        !target.contains(where: { "[]|\n\r".contains($0) }) && target.count <= 80
    }

    private var hasTopic: Bool { !target.isEmpty && entry.topics.contains(target) }

    private var canSave: Bool {
        validTopic && (!selected.isEmpty || (!target.isEmpty && !hasTopic) || !task.isEmpty) &&
            !book.readOnly && !book.savingBatch && !book.importing
    }

    var body: some View {
        VStack(spacing: 0) {
            JournalSheetHeader(title: "整理这条记录") { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset).padding(.vertical, JournalStyle.Space.regular)
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    Text(verbatim: entry.text.isEmpty ? entry.mediaSummary : String(entry.text.prefix(180)))
                        .lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(JournalStyle.Space.regular)
                        .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                    if !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack(spacing: JournalStyle.Space.small) {
                            Button { outline = entry } label: {
                                Label("AI 整理", systemImage: JournalIcon.organizeAI)
                                    .frame(maxWidth: .infinity, minHeight: JournalStyle.actionHeight)
                            }
                            .help("从完整原文提炼摘要与分节要点")
                            Button { showingInsights = true } label: {
                                Label("关联洞察", systemImage: JournalIcon.insights)
                                    .frame(maxWidth: .infinity, minHeight: JournalStyle.actionHeight)
                            }
                            .help("选择相关记录，分析它们之间的联系")
                        }
                        .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                        .buttonStyle(JournalActionStyle(selected: true, radius: JournalStyle.Radius.button))
                    }
                    if let ideas {
                        Text(ideas.tip).foregroundStyle(Color.leaf).lineSpacing(4)
                        if !ideas.tags.isEmpty {
                            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                                Text("建议标签").font(.headline)
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: JournalStyle.Space.small) { tags(ideas.tags) }.fixedSize()
                                    VStack(alignment: .leading, spacing: JournalStyle.Space.small) { tags(ideas.tags) }
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            Text("关联主题").font(.headline)
                            TextField("关联主题", text: $topic, prompt: Text("例如，城市观察").foregroundColor(.hint))
                                .focused($field, equals: .topic).journalField(focused: field == .topic)
                            if !target.isEmpty {
                                Text(hasTopic ? "这条记录已经关联该主题。" :
                                     validTopic ? "将在文末添加 [[\(target)]]" : "主题不能包含方括号、竖线或换行，最多 80 字。")
                                    .font(.footnote).foregroundStyle(validTopic ? Color.quiet : .caution)
                            }
                        }
                        if !ideas.related.isEmpty {
                            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                                Text("可能相关的记录").font(.headline)
                                ForEach(ideas.related) { item in relatedCard(item) }
                            }
                        }
                        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            Text("下一步").font(.headline)
                            TextField("下一步", text: $next, prompt: Text("写下具体动作，自动生成待办").foregroundColor(.hint))
                                .focused($field, equals: .next).journalField(focused: field == .next)
                            Text("标签和待办建议在本机生成，保存后追加到原文。")
                                .foregroundStyle(Color.quiet).font(.footnote)
                            if !issue.isEmpty { Text(issue).foregroundStyle(Color.caution) }
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.font(.system(size: 15)).padding(.horizontal, JournalStyle.sheetInset)
                    .padding(.bottom, JournalStyle.Space.regular).journalScrollContent()
            }.scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.basedOnSize)
            HStack {
                Button { dismiss() } label: {
                    Text("先不整理").padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                }
                .buttonStyle(JournalActionStyle()).foregroundStyle(Color.quiet)
                Spacer()
                Button("保存") { apply() }
                    .buttonStyle(JournalButton())
                    .disabled(!canSave)
            }.padding(.horizontal, JournalStyle.sheetInset).padding(.vertical, JournalStyle.Space.regular)
        }
        .background(Color.canvas).foregroundStyle(Color.ink).sheetSize(480, 584)
        .sheet(item: $outline) { LongRecordPanel(entry: $0) }
        .sheet(isPresented: $showingInsights) { InsightPanel(entry: entry) }
        .task {
            let all = book.entries
            let current = entry
            ideas = await Task.detached(priority: .userInitiated) {
                JournalSuggestions(text: current.text, entries: all, excluding: current.id)
            }.value
        }
    }

    private func relatedCard(_ item: JournalEntry) -> some View {
        let links = item.linkedTopics.prefix(6)
        return VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text(item.day).font(.caption).foregroundStyle(Color.quiet)
            Text(verbatim: String(item.text.prefix(120))).lineLimit(3)
            if !links.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: JournalStyle.Space.tight) {
                        ForEach(links, id: \.self) { name in
                            Button { topic = name } label: {
                                Label(name, systemImage: JournalIcon.link).foregroundStyle(Color.leaf)
                                    .lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: 220, minHeight: JournalStyle.rowHeight)
                                    .padding(.horizontal, JournalStyle.Space.small)
                            }
                            .buttonStyle(JournalActionStyle(selected: target == name))
                            .accessibilityAddTraits(target == name ? .isSelected : [])
                            .help("关联到 [[\(name)]]")
                        }
                    }
                }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .padding(JournalStyle.Space.medium).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
    }

    private func tags(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            Button {
                if selected.contains(name) { selected.removeAll { $0 == name } }
                else { selected.append(name) }
            } label: {
                Text("#" + name).lineLimit(1)
            }
            .buttonStyle(JournalButton(primary: selected.contains(name)))
        }
    }

    private func apply() {
        guard canSave else { return }
        guard let current = book.entries.first(where: { $0.id == entry.id && $0.deletedAt == nil }),
              current.text == entry.text else {
            issue = "记录已更新，请关闭后重新整理。"
            return
        }
        var links = selected.map { "#" + $0 }
        if !target.isEmpty && !current.topics.contains(target) { links.append("[[" + target + "]]") }
        let ok = book.change(entry.id) { note in
            if !links.isEmpty { note.text += "\n\n" + links.joined(separator: "  ") }
            if !task.isEmpty { note.text += "\n- [ ] " + task }
        }
        if ok { dismiss() }
        else { issue = book.problem ?? "无法保存，请稍后重试。"; book.problem = nil }
    }
}
