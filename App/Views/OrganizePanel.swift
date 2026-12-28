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
            JournalSheetHeader(title: "整理这条记录") { dismiss() }.padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    Text(verbatim: entry.text.isEmpty ? entry.mediaSummary : String(entry.text.prefix(180)))
                        .lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15).background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                    Button { showingInsights = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: JournalIcon.insights)
                            Text("关联洞察").fontWeight(.medium)
                            Spacer()
                            Text("发送前确认").font(JournalStyle.TypeStyle.caption)
                            Image(systemName: JournalIcon.forward).font(.caption)
                        }
                        .padding(13).foregroundStyle(Color.leaf)
                        .background(Color.selection, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                    }.buttonStyle(.plain).accessibilityLabel("关联洞察")
                        .disabled(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let ideas {
                        Text(ideas.tip).foregroundStyle(Color.leaf).lineSpacing(4)
                        if !ideas.tags.isEmpty {
                            Text("建议标签").font(.headline)
                            ViewThatFits(in: .horizontal) {
                                HStack { tags(ideas.tags) }.fixedSize()
                                VStack(alignment: .leading) { tags(ideas.tags) }
                            }
                        }
                        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            Text("关联主题").font(.headline)
                            TextField("关联主题", text: $topic, prompt: Text("例如，城市观察").foregroundColor(.hint))
                                .focused($field, equals: .topic).journalField(focused: field == .topic)
                            if !target.isEmpty {
                                Text(hasTopic ? "这条记录已经关联该主题。" :
                                     validTopic ? "将在文末添加 [[\(target)]]" : "主题不能包含方括号、竖线或换行，最多 80 字。")
                                    .font(.footnote).foregroundStyle(validTopic ? Color.quiet : .orange)
                            }
                        }
                        if !ideas.related.isEmpty {
                            Text("可能相关的记录").font(.headline)
                            ForEach(ideas.related) { item in
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(item.day).font(.caption).foregroundStyle(Color.quiet)
                                    Text(verbatim: String(item.text.prefix(120))).lineLimit(3)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack {
                                            ForEach(item.linkedTopics.prefix(6), id: \.self) { name in
                                                Button { topic = name } label: {
                                                    Label(name, systemImage: JournalIcon.link).foregroundStyle(Color.leaf)
                                                }.buttonStyle(.plain).help("关联到同一主题")
                                            }
                                        }
                                    }
                                }
                                .padding(JournalStyle.Space.medium).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                            }
                        }
                        Text("下一步").font(.headline)
                        TextField("下一步", text: $next, prompt: Text("写下具体动作，自动生成待办").foregroundColor(.hint))
                            .focused($field, equals: .next).journalField(focused: field == .next)
                        Text("标签和待办建议在本机生成，保存后追加到原文。")
                            .foregroundStyle(Color.quiet).font(.footnote)
                        if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.font(.system(size: 15)).padding(.horizontal, 20).padding(.bottom, 18).journalScrollContent()
            }.scrollDismissesKeyboard(.interactively)
            HStack {
                Button("先不整理") { dismiss() }.buttonStyle(.plain).foregroundStyle(Color.quiet)
                Spacer()
                Button("保存") { apply() }
                    .buttonStyle(JournalButton())
                    .disabled(!canSave)
            }.padding(20)
        }
        .background(Color.canvas).foregroundStyle(Color.ink).sheetSize(480, 584)
        .sheet(isPresented: $showingInsights) { InsightPanel(entry: entry) }
        .task {
            let all = book.entries
            let current = entry
            ideas = await Task.detached(priority: .userInitiated) {
                JournalSuggestions(text: current.text, entries: all, excluding: current.id)
            }.value
        }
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

struct ReviewPanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var week: WeekReview?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            JournalSheetHeader(title: "一周回顾") { dismiss() }.padding(20)
            ScrollView {
                if let week {
                    VStack(alignment: .leading, spacing: 17) {
                        Text("最近 7 天写了 \(week.total) 条记录，\(week.pending) 条还有待办。")
                            .font(.system(size: 15)).foregroundStyle(Color.quiet)
                        HStack(alignment: .bottom, spacing: 10) {
                            ForEach(week.days) { day in
                                Button {
                                    book.select(.day(day.id))
                                } label: {
                                    VStack(spacing: 9) {
                                        Text("\(day.count)").font(.caption.weight(.medium))
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(day.count == 0 ? Color.hairline : day.id == book.today ? .sunshine : .leaf)
                                            .frame(width: 23, height: barHeight(day, week))
                                        Text(String(day.id.suffix(5)).replacingOccurrences(of: "-", with: "/"))
                                            .font(.system(size: 11, design: .rounded))
                                            .lineLimit(1).minimumScaleFactor(0.7)
                                    }.frame(maxWidth: .infinity)
                                }.buttonStyle(.plain).accessibilityLabel("\(day.id)，\(day.count) 条")
                            }
                        }.padding(.vertical, 17).padding(.horizontal, 9)
                            .background(Color.paper, in: RoundedRectangle(cornerRadius: 15))
                        if !week.topics.isEmpty {
                            Text("经常写到的主题").font(.headline)
                            ForEach(week.topics, id: \.self) { name in
                                Button {
                                    book.select(.topic(name))
                                } label: {
                                    HStack {
                                        Image(systemName: book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link)
                                        Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Image(systemName: JournalIcon.viewRecords)
                                    }.frame(minHeight: JournalStyle.rowHeight).padding(.horizontal, JournalStyle.Space.small)
                                        .foregroundStyle(Color.leaf).contentShape(Rectangle())
                                }.buttonStyle(.plain).journalHover().help(name)
                            }
                        }
                        Text("这周哪件小事最值得记住？有什么值得继续做？")
                            .font(.system(size: 15)).foregroundStyle(Color.quiet).lineSpacing(4)
                        Button(book.draft.text.isEmpty ? "写一篇周记" : "把提纲追加到草稿") {
                            if !book.draft.text.isEmpty { book.draft.text += "\n\n" }
                            book.draft.text += week.writingPrompt
                            if book.draft.day == nil { book.draft.day = book.today }
                            book.compose()
                        }.buttonStyle(JournalButton()).disabled(book.readOnly)
                    }.padding(.horizontal, 20).padding(.bottom, 20).journalScrollContent()
                } else {
                    ProgressView().padding()
                }
            }.frame(maxWidth: .infinity)
        }.background(Color.canvas).foregroundStyle(Color.ink)
            .sheetSize(472, 536)
            .task {
                let entries = book.entries
                week = await Task.detached { WeekReview(entries: entries) }.value
            }
    }

    private func barHeight(_ day: WeekReview.Day, _ week: WeekReview) -> CGFloat {
        let high = max(1, week.days.map(\.count).max() ?? 1)
        return 5 + 82 * CGFloat(day.count) / CGFloat(high)
    }
}
