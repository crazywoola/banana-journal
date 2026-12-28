import SwiftUI
import JournalCore

/// Search is local to the picker. It doesn't change the list behind the editor.
struct EntryReferencePicker: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @State private var query = ""
    @State private var results: [UUID] = []
    @State private var completed: Search?
    let select: (JournalEntry) -> Void

    private struct Search: Hashable {
        let query: String
        let revision: Int
    }

    var body: some View {
        let request = Search(query: query, revision: book.libraryRevision)
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            JournalSheetHeader(title: "引用日记") { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset)
            JournalSearchField(title: "搜索正文或日期", text: $query, focused: $searching,
                               identifier: "reference.search")
                .padding(.horizontal, JournalStyle.sheetInset)
            if completed != request {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView(query.isEmpty ? "还没有可引用的日记" : "没有匹配的日记",
                                       systemImage: query.isEmpty ? JournalIcon.journal : JournalIcon.search,
                                       description: Text(query.isEmpty ? "写下并保存一条记录后，就可以在这里引用它。" :
                                                            "试试其他关键词，或用 2026-01 这样的日期查找。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, JournalStyle.sheetInset)
            } else {
                HStack(spacing: JournalStyle.Space.small) {
                    Text(query.isEmpty ? "最近记录" : "搜索结果")
                    JournalCount(value: results.count)
                }
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, JournalStyle.sheetInset)
                ScrollView {
                    LazyVStack(spacing: JournalStyle.Space.tight) {
                        ForEach(results, id: \.self) { id in
                            if let item = book.referenceTarget(id) {
                                ReferenceRow(entry: item, icon: JournalIcon.add) {
                                    select(item)
                                    dismiss()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .journalScrollContent()
                }
                .id(request)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .padding(.vertical, JournalStyle.Space.regular)
        .sheetSize(480, 490)
        .task(id: request) {
            if !request.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            }
            let found = await book.referenceResults(request.query, excluding: book.editing)
            guard !Task.isCancelled else { return }
            results = found
            completed = request
        }
        .onAppear { searching = true }
    }
}

/// Keep the timeline scannable. The full relationship list appears only on demand.
struct EntryReferenceStrip: View {
    @Environment(Notebook.self) private var book
    let id: UUID
    let open: (UUID) -> Void

    var body: some View {
        let outgoing = book.citations(from: id)
        let incoming = book.citations(to: id)
        if !outgoing.isEmpty || !incoming.isEmpty {
            HStack(spacing: JournalStyle.Space.small) {
                if let first = outgoing.first {
                    Button { open(outgoing.count == 1 ? first : id) } label: {
                        HStack(spacing: JournalStyle.Space.small) {
                            Label("引用", systemImage: JournalIcon.reference).fixedSize()
                            if outgoing.count == 1 {
                                Text(verbatim: book.referenceTarget(first).map(referenceSummary) ?? "原记录不可用")
                                    .lineLimit(1).foregroundStyle(Color.quiet)
                            } else {
                                JournalCount(value: outgoing.count, active: true)
                            }
                        }
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                    }
                    .buttonStyle(JournalActionStyle())
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                    .accessibilityIdentifier("reference.outgoing")
                }
                if let first = incoming.first {
                    Button { open(incoming.count == 1 ? first : id) } label: {
                        HStack(spacing: JournalStyle.Space.small) {
                            Label("被引用", systemImage: JournalIcon.backlink)
                            JournalCount(value: incoming.count)
                        }
                        .fixedSize().padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                    }
                    .buttonStyle(JournalActionStyle()).layoutPriority(1)
                    .accessibilityLabel("被 \(incoming.count) 条日记引用")
                    .accessibilityIdentifier("reference.incoming")
                }
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
        }
    }
}

/// Walk one entry at a time rather than recursively embedding notes. The sheet
/// preserves a draft, a pending inline edit and the original feed's scroll position.
struct EntryReferenceReader: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let reference: JournalReference
    @State private var path: [UUID] = []
    @State private var topicHint = false
    private var current: UUID { path.last ?? reference.id }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.small) {
                if !path.isEmpty {
                    ToolButton(icon: JournalIcon.back, label: "返回上一条") {
                        path.removeLast()
                        topicHint = false
                    }
                }
                JournalSheetHeader(title: "关联日记") { dismiss() }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            if let entry = book.referenceTarget(current) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                        HStack {
                            ReferenceDate(entry: entry)
                            Spacer()
                            ToolButton(icon: JournalIcon.copy, label: "复制引用") {
                                Clipboard.copy(JournalReference.markdown(for: entry))
                            }
                        }
                        if !entry.text.isEmpty {
                            MarkdownBody(text: entry.text, onTopic: openTopic, onReference: follow, onToggleTask: nil)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !entry.media.isEmpty { JournalMediaView(media: entry.media) }
                        if topicHint {
                            Text("返回编辑器完成写作后，再打开主题。")
                                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        }
                        related("引用", icon: JournalIcon.reference, ids: book.citations(from: current))
                        related("被引用", icon: JournalIcon.backlink, ids: book.citations(to: current))
                    }
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .journalScrollContent()
                }
                .id(current).scrollBounceBehavior(.basedOnSize)
            } else {
                ContentUnavailableView("原记录不可用", systemImage: JournalIcon.journal,
                                       description: Text("请检查回收站，或等待对应的日记同步到本机。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, JournalStyle.sheetInset)
            }
        }
        .padding(.vertical, JournalStyle.Space.regular)
        .sheetSize(540, 500)
    }

    @ViewBuilder private func related(_ title: String, icon: String, ids: [UUID]) -> some View {
        if !ids.isEmpty {
            HStack(spacing: JournalStyle.Space.small) {
                Label(title, systemImage: icon)
                JournalCount(value: ids.count)
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
            .padding(.top, JournalStyle.Space.small)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ForEach(ids, id: \.self) { id in
                ReferenceRow(entry: book.referenceTarget(id), icon: JournalIcon.forward) { follow(id) }
            }
        }
    }

    private func follow(_ id: UUID) {
        guard id != current else { return }
        topicHint = false
        if id == reference.id { path.removeAll() }
        else if let seen = path.firstIndex(of: id) { path.removeSubrange((seen + 1)...) }
        else { path.append(id) }
    }

    private func openTopic(_ name: String) {
        guard book.canNavigate else { topicHint = true; return }
        dismiss()
        book.select(.topic(name))
    }
}

private struct ReferenceDate: View {
    let entry: JournalEntry
    var body: some View {
        HStack(spacing: JournalStyle.Space.small) {
            if let mood = entry.mood { Text(mood).accessibilityLabel(JournalMood.label(mood)) }
            Text(verbatim: entry.day)
            Text(verbatim: entry.sourceID == nil ? JournalDate.clock(entry.createdAt) : "Logseq")
            if entry.isStarred { Image(systemName: JournalIcon.starred).foregroundStyle(Color.sunshine) }
        }
        .font(JournalStyle.TypeStyle.caption).monospacedDigit().foregroundStyle(Color.quiet)
    }
}

private func referenceSummary(_ entry: JournalEntry) -> String {
    if entry.text.isEmpty { return entry.mediaSummary }
    let clipped = String(entry.text.prefix(240))
    let visible = String(MarkdownInline.render(clipped).characters)
    return visible.split(whereSeparator: \.isNewline).joined(separator: " ")
}

extension JournalEntry {
    var mediaSummary: String {
        let movies = media.filter(\.isVideo).count
        return [media.count > movies ? "\(media.count - movies) 张图片" : nil,
                movies > 0 ? "\(movies) 段视频" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct ReferenceRow: View {
    let entry: JournalEntry?
    let icon: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: JournalStyle.Space.medium) {
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    if let entry {
                        ReferenceDate(entry: entry)
                        Text(verbatim: referenceSummary(entry))
                            .font(JournalStyle.TypeStyle.body).lineLimit(2).multilineTextAlignment(.leading)
                            .foregroundStyle(Color.ink)
                    } else {
                        Text("原记录不可用").font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: icon).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                    .frame(width: 20).accessibilityHidden(true)
            }
            .padding(.horizontal, JournalStyle.Space.small)
            .padding(.vertical, JournalStyle.Space.small)
            .frame(minHeight: JournalStyle.rowHeight)
        }
        .buttonStyle(JournalActionStyle())
    }
}
