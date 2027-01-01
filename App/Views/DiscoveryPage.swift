import SwiftUI
import JournalCore

/// A group is a reading context. Changing it never changes the journal's filters or draft.
struct DiscoveryPage: View {
    @Environment(Notebook.self) private var book
    @State private var collection: Discovery?
    @State private var reading: Reading?
    @State private var insights: Discovery.Group?
    @State private var updating = false

    private struct Reading: Identifiable {
        let id: UUID
        let group: Discovery.Group
    }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            if let collection {
                if collection.groups.isEmpty {
                    empty(collection.entryCount)
                } else {
                    let index = min(book.discoveryPosition, collection.groups.count - 1)
                    controls(collection.groups, index: index)
                    card(collection.groups[index])
                }
            } else {
                ProgressView("正在本机查找关联…")
                    .controlSize(.small).font(JournalStyle.TypeStyle.body)
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discovery.page")
        .task(id: book.libraryRevision) {
            let snapshot = book.entries
            updating = true
            let work = Task.detached(priority: .userInitiated) { try Discovery(entries: snapshot) }
            let loaded = await withTaskCancellationHandler {
                try? await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            updating = false
            guard let loaded else { return }
            // A star edit or sync may reorder the groups while a reader is open.
            let position = book.discoveryPosition
            if let groups = collection?.groups, groups.indices.contains(position) {
                let current = groups[position]
                book.discoveryPosition = loaded.groups.firstIndex { $0.id == current.id } ??
                    loaded.groups.firstIndex { $0.kind == current.kind && $0.title == current.title } ?? 0
            }
            book.discoveryPosition = min(book.discoveryPosition, max(0, loaded.groups.count - 1))
            collection = loaded
        }
        .sheet(item: $reading) { item in
            DiscoveryReader(group: item.group, initial: item.id)
        }
        .sheet(item: $insights) { group in InsightPanel(entries: group.entries) }
    }

    private func empty(_ count: Int) -> some View {
        JournalPageEmpty(title: count == 0 ? "写下第一条文字记录" : "再写一条，就能一起回看",
                         detail: "有两条文字记录后，蕉记会在本机按主题、用词和心情寻找联系。",
                         icon: JournalIcon.discovery,
                         actionTitle: book.readOnly ? nil : "写记录", action: { book.compose() })
            .accessibilityElement(children: .contain).accessibilityIdentifier("discovery.empty")
    }

    private func controls(_ groups: [Discovery.Group], index: Int) -> some View {
        @Bindable var book = book
        return HStack(spacing: JournalStyle.Space.tight) {
            Label("本机推荐", systemImage: JournalIcon.privacy)
                .foregroundStyle(Color.quiet).font(JournalStyle.TypeStyle.label)
                .help("只在本机查找关联，不发送记录")
            if updating { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
            if groups.count > 1 {
                ToolButton(icon: JournalIcon.back, label: "上一组", size: 14) {
                    book.discoveryPosition = (index + groups.count - 1) % groups.count
                }
                .accessibilityIdentifier("discovery.previous")
                Menu {
                    Picker("选择一组记录", selection: $book.discoveryPosition) {
                        ForEach(groups.indices, id: \.self) { i in
                            Label(groups[i].heading, systemImage: groups[i].icon(tags: book.taggedNames)).tag(i)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    JournalMenuLabel(title: "\(index + 1) / \(groups.count)").monospacedDigit()
                }
                .quietMenu().help("选择一组记录")
                .accessibilityLabel("第 \(index + 1) 组，共 \(groups.count) 组")
                .accessibilityIdentifier("discovery.groups")
                ToolButton(icon: JournalIcon.forward, label: "下一组", size: 14) {
                    book.discoveryPosition = (index + 1) % groups.count
                }
                .accessibilityIdentifier("discovery.shuffle")
            }
        }
        .frame(minHeight: JournalStyle.tool)
    }

    private func card(_ group: Discovery.Group) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.small) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: JournalStyle.Space.small) {
                        if group.kind != .mood {
                            Image(systemName: group.icon(tags: book.taggedNames)).foregroundStyle(Color.leaf)
                        }
                        Text(verbatim: group.heading)
                            .lineLimit(2).truncationMode(.middle).help(group.heading)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .font(JournalStyle.TypeStyle.sheetTitle)
                    Text(group.reason).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if group.kind == .topic {
                    ToolButton(icon: JournalIcon.graph, label: "在知识图谱中查看\(group.title)") {
                        book.openGraph(for: group.title)
                    }
                    .disabled(!book.canNavigate || updating)
                    .accessibilityIdentifier("discovery.graph")
                }
            }
            .padding(.horizontal, JournalStyle.Space.small)
            .padding(.bottom, JournalStyle.Space.small)
            ForEach(group.entries) { item in
                rule
                if let entry = book.referenceTarget(item.id) {
                    row(entry, group: group)
                }
            }
            rule
            HStack(spacing: JournalStyle.Space.small) {
                if group.kind == .topic {
                    Button { book.select(.topic(group.title), retainingSource: true) } label: {
                        Label("查看主题", systemImage: JournalIcon.viewRecords)
                            .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                            .padding(.horizontal, JournalStyle.Space.small)
                            .frame(minHeight: JournalStyle.actionHeight)
                    }
                    .buttonStyle(JournalActionStyle()).fixedSize()
                    .disabled(!book.canNavigate || updating)
                    .accessibilityIdentifier("discovery.topic")
                }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    Text("发送前可调整选择").font(JournalStyle.TypeStyle.caption)
                        .foregroundStyle(Color.quiet).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                Button { insights = group } label: {
                    Label("关联洞察", systemImage: JournalIcon.insights)
                }
                .buttonStyle(JournalButton(primary: false)).fixedSize()
                .help("预览并选择要发送的记录")
                .accessibilityHint("发送前可调整选择")
                .accessibilityIdentifier("discovery.insights")
                .disabled(updating)
            }
            .padding(.top, JournalStyle.Space.small)
            .padding(.trailing, JournalStyle.Space.small)
        }
        .padding(.horizontal, JournalStyle.Space.medium)
        .padding(.vertical, JournalStyle.sheetInset)
        .paperSurface(radius: JournalStyle.Radius.card)
    }

    private var rule: some View {
        Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, JournalStyle.Space.small)
    }

    private func row(_ entry: JournalEntry, group: Discovery.Group) -> some View {
        let excerpt = entry.readingExcerpt(near: group.kind == .word ? group.title : nil)
        return HStack(alignment: .top, spacing: JournalStyle.Space.tight) {
            Button { reading = Reading(id: entry.id, group: group) } label: {
                VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                    HStack(spacing: JournalStyle.Space.small) {
                        DiscoveryDate(entry: entry)
                        Image(systemName: JournalIcon.forward).font(JournalStyle.menuChevron)
                            .foregroundStyle(Color.hint)
                    }
                    Text(group.highlight(excerpt)).font(.system(size: 16)).lineSpacing(4)
                        .multilineTextAlignment(.leading).lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(JournalStyle.Space.small)
            }
            .accessibilityLabel("查看 \(entry.day) 的原文，\(excerpt.prefix(60))")
            .help("查看原文")
            .accessibilityIdentifier("discovery.entry")
            Button { book.change(entry.id) { $0.isStarred.toggle() } } label: {
                Image(systemName: entry.isStarred ? JournalIcon.starred : JournalIcon.star)
                    .font(.system(size: 16))
                    .foregroundStyle(entry.isStarred ? Color.sunshine : .quiet)
                    .frame(width: JournalStyle.tool, height: JournalStyle.tool)
            }
            .disabled(book.readOnly || book.savingBatch || book.importing)
            .accessibilityLabel(entry.isStarred ? "取消星标" : "添加星标")
            .help(entry.isStarred ? "取消星标" : "添加星标")
            .accessibilityIdentifier("discovery.star")
        }
        .buttonStyle(JournalActionStyle())
    }
}

private struct DiscoveryDate: View {
    let entry: JournalEntry

    var body: some View {
        HStack(spacing: JournalStyle.Space.small) {
            if let mood = entry.mood {
                Text(mood).accessibilityLabel(JournalMood.label(mood))
            }
            Text(verbatim: entry.day)
            Text(verbatim: entry.sourceID == nil ? JournalDate.clock(entry.createdAt) : "Logseq")
        }
        .font(JournalStyle.TypeStyle.label).monospacedDigit().foregroundStyle(Color.quiet)
    }
}

/// Keep the order fixed while reading, but always resolve the current contents from the library.
private struct DiscoveryReader: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let group: Discovery.Group
    @State private var index: Int
    @State private var reference: JournalReference?

    init(group: Discovery.Group, initial: UUID) {
        self.group = group
        _index = State(initialValue: group.id.firstIndex(of: initial) ?? 0)
    }

    var body: some View {
        let id = group.entries[index].id
        let entry = book.referenceTarget(id)
        VStack(alignment: .leading, spacing: 0) {
            JournalSheetHeader(title: group.heading) { dismiss() }
                .lineLimit(2).truncationMode(.middle)
                .padding(.horizontal, JournalStyle.sheetInset)
                .padding(.vertical, JournalStyle.Space.regular)
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                        DiscoveryDate(entry: entry)
                        if !entry.text.isEmpty {
                            MarkdownBody(text: entry.text, onTopic: openTopic,
                                         onReference: { reference = JournalReference($0) }, onToggleTask: nil)
                        }
                        if !entry.media.isEmpty { JournalMediaView(media: entry.media) }
                        EntryReferenceStrip(id: id) { reference = JournalReference($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .padding(.bottom, JournalStyle.Space.regular)
                    .journalScrollContent()
                }
                .id(id).scrollBounceBehavior(.basedOnSize)
            } else {
                ContentUnavailableView("原记录不可用", systemImage: JournalIcon.journal,
                                       description: Text("请检查回收站，或等待日记同步。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: JournalStyle.Space.small) {
                ToolButton(icon: JournalIcon.back, label: "上一条") { index -= 1 }
                    .disabled(index == 0).accessibilityIdentifier("discovery.reader.previous")
                Text("\(index + 1) / \(group.entries.count)").monospacedDigit()
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                ToolButton(icon: JournalIcon.forward, label: "下一条") { index += 1 }
                    .disabled(index + 1 == group.entries.count).accessibilityIdentifier("discovery.reader.next")
                Spacer(minLength: 0)
                if let entry {
                    Button {
                        dismiss()
                        book.select(.day(entry.day), retainingSource: true)
                    } label: { Label("查看当天", systemImage: JournalIcon.calendar) }
                    .buttonStyle(JournalButton(primary: false))
                    .disabled(!book.canNavigate).accessibilityIdentifier("discovery.day")
                }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.vertical, JournalStyle.Space.regular)
        }
        .foregroundStyle(Color.ink).sheetSize(540, 518)
        .sheet(item: $reference) { EntryReferenceReader(reference: $0) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("discovery.original")
    }

    private func openTopic(_ name: String) {
        guard book.canNavigate else { return }
        dismiss()
        book.select(.topic(name), retainingSource: true)
    }
}

private extension Discovery.Group {
    var heading: String {
        kind == .mood ? title + "  " + JournalMood.label(title) : title
    }

    func icon(tags: Set<String>) -> String {
        switch kind {
        case .topic: tags.contains(title) ? JournalIcon.tag : JournalIcon.link
        case .word: JournalIcon.quote
        case .mood: JournalIcon.mood
        case .timeline: JournalIcon.history
        }
    }

    var reason: String {
        let link: String
        switch kind {
        case .topic: link = "共同主题"
        case .word: link = "共同用词"
        case .mood: link = "相同心情"
        case .timeline: link = "时间对照"
        }
        let span = spanDays > 0 ? "相隔 \(spanDays) 天" : "写于同一天"
        return "\(link)  ·  \(entries.count) 条记录  ·  \(span)"
    }

    func highlight(_ excerpt: String) -> AttributedString {
        var text = AttributedString(excerpt)
        if kind == .topic || kind == .word, let range = text.range(of: title, options: .caseInsensitive) {
            text[range].foregroundColor = .leaf
            text[range].font = .system(size: 16, weight: .medium)
        }
        return text
    }
}

extension JournalEntry {
    /// A non-interactive snippet. Show the passage around a match and keep links in the reader.
    func readingExcerpt(near word: String? = nil) -> String {
        guard !text.isEmpty else { return mediaSummary }
        let sample = String(text.prefix(word == nil ? 280 : 4096))
        var start = sample.startIndex
        if let word, let match = sample.range(of: word, options: .caseInsensitive) {
            start = sample.index(match.lowerBound, offsetBy: -18, limitedBy: sample.startIndex) ?? sample.startIndex
        }
        let source = String(sample[start...].prefix(280))
        let plain = MarkdownPreview.blocks(source).map(\.text).joined(separator: " ")
        let inline = MarkdownInline.render(plain)
        let excerpt = inline.runs.map { run -> String in
            let content = String(inline.characters[run.range])
            guard let url = run.link, MarkdownInline.topic(for: url) != nil,
                  content.hasPrefix("[["), content.hasSuffix("]]") else { return content }
            let name = content.dropFirst(2).dropLast(2)
            return String(name.split(separator: "|", maxSplits: 1).last ?? name)
        }.joined().split(whereSeparator: \.isNewline).joined(separator: " ")
        return (start == sample.startIndex ? "" : "…") + (excerpt.isEmpty ? source : excerpt)
    }
}
