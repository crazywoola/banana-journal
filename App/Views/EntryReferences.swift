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
        let request = Search(query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                             revision: book.libraryRevision)
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            JournalSheetHeader(title: "引用日记") { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset)
            JournalSearchField(title: "搜索正文或日期", text: $query, focused: $searching,
                               identifier: "reference.search")
                .padding(.horizontal, JournalStyle.sheetInset)
            if completed == nil || (completed != request && results.isEmpty) {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView(request.query.isEmpty ? "还没有可引用的日记" : "没有匹配的日记",
                                       systemImage: request.query.isEmpty ? JournalIcon.journal : JournalIcon.search,
                                       description: Text(request.query.isEmpty ? "写下并保存一条记录后，就可以在这里引用它。" :
                                                            "试试其他关键词，或输入月份，如 \(book.today.prefix(7))。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, JournalStyle.sheetInset)
            } else {
                HStack(spacing: JournalStyle.Space.small) {
                    Text(request.query.isEmpty ? "最近记录" : "搜索结果")
                    if completed == request { JournalCount(value: results.count) }
                    else { ProgressView().controlSize(.small) }
                }
                .frame(minHeight: 21)
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, JournalStyle.sheetInset)
                ScrollView {
                    LazyVStack(spacing: JournalStyle.Space.tight) {
                        ForEach(results, id: \.self) { id in
                            if let item = book.referenceTarget(id) {
                                ReferenceRow(entry: item, icon: JournalIcon.add, query: completed?.query ?? "") {
                                    guard completed == request else { return }
                                    select(item)
                                    dismiss()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, JournalStyle.sheetInset - JournalStyle.Space.small)
                    .journalScrollContent()
                }
                // Keep the previous list in place during IME input, but never insert a stale hit.
                .allowsHitTesting(completed == request)
                .accessibilityHidden(completed != request)
                .id(completed)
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
    @State private var copied = false
    @State private var jump: Section?
    @State private var places = ReadingPlaces()
    private var current: UUID { path.last ?? reference.id }

    private enum Section { case text, links }

    // Updating the reading position must not re-render Markdown on every scroll.
    private final class ReadingPlaces {
        var anchors: [UUID: UnitPoint] = [:]
    }

    var body: some View {
        let entry = book.referenceTarget(current)
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                HStack(spacing: JournalStyle.Space.tight) {
                    if !path.isEmpty {
                        ToolButton(icon: JournalIcon.back, label: "返回上一条") { path.removeLast() }
                            .keyboardShortcut("[", modifiers: .command)
                    }
                    Text("关联日记").font(JournalStyle.TypeStyle.sheetTitle)
                        .foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let entry {
                        if let jump {
                            Button { proxy.scrollTo(jump, anchor: .top) } label: {
                                Label(jump == .links ? "查看关联" : "回到正文",
                                      systemImage: jump == .links ? JournalIcon.down : JournalIcon.up)
                                    .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.leaf)
                                    .padding(.horizontal, JournalStyle.Space.tight).frame(minHeight: JournalStyle.tool)
                            }
                            .buttonStyle(JournalActionStyle())
                        }
                        ToolButton(icon: copied ? JournalIcon.success : JournalIcon.copy,
                                   label: copied ? "已复制引用" : "复制引用", active: copied) {
                            Clipboard.copy(JournalReference.markdown(for: entry))
                            copied = true
                        }
                    }
                    ToolButton(icon: JournalIcon.close, label: "关闭") { dismiss() }
                }
                .padding(.horizontal, JournalStyle.sheetInset)
                if topicHint {
                    Text("请先回到编辑器完成写作，再打开主题。")
                        .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        .padding(.horizontal, JournalStyle.sheetInset)
                }
                if let entry {
                    document(entry)
                } else {
                    ContentUnavailableView("原记录不可用", systemImage: JournalIcon.journal,
                                           description: Text("请检查回收站，或等待对应的日记同步到本机。"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, JournalStyle.sheetInset)
                }
            }
        }
        .padding(.vertical, JournalStyle.Space.regular)
        .sheetSize(540, 500)
        .onChange(of: current) {
            copied = false
            topicHint = false
            jump = nil
        }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = false
        }
    }

    private func document(_ entry: JournalEntry) -> some View {
        let outgoing = book.citations(from: entry.id)
        let incoming = book.citations(to: entry.id)
        let linked = !outgoing.isEmpty || !incoming.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: JournalStyle.Space.large) {
                VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                    ReferenceDate(entry: entry)
                    if !entry.text.isEmpty {
                        MarkdownBody(text: entry.text, onTopic: openTopic, onReference: follow, onToggleTask: nil)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !entry.media.isEmpty { JournalMediaView(media: entry.media) }
                }
                .id(Section.text)
                .onGeometryChange(for: Section?.self) { geometry in
                    guard linked, let visible = geometry.bounds(of: .scrollView) else { return nil }
                    if geometry.size.height > visible.maxY { return .links }
                    return visible.minY > JournalStyle.rowHeight ? .text : nil
                } action: { jump = $0 }
                if linked {
                    LazyVStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                        related("引用", icon: JournalIcon.reference, ids: outgoing)
                        related("被引用", icon: JournalIcon.backlink, ids: incoming)
                    }
                    .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
                    .id(Section.links)
                }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .journalScrollContent()
            .onGeometryChange(for: CGFloat.self) { geometry in
                guard let visible = geometry.bounds(of: .scrollView),
                      geometry.size.height > visible.height else { return 0 }
                return min(1, max(0, visible.minY / (geometry.size.height - visible.height)))
            } action: { places.anchors[entry.id] = UnitPoint(x: 0.5, y: $0) }
        }
        .defaultScrollAnchor(places.anchors[entry.id] ?? .top)
        .id(entry.id).scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func related(_ title: String, icon: String, ids: [UUID]) -> some View {
        if !ids.isEmpty {
            HStack(spacing: JournalStyle.Space.small) {
                Label(title, systemImage: icon)
                JournalCount(value: ids.count)
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
            .padding(.top, JournalStyle.Space.regular)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ForEach(ids, id: \.self) { id in
                ReferenceRow(entry: book.referenceTarget(id), icon: JournalIcon.forward) { follow(id) }
                    .padding(.horizontal, -JournalStyle.Space.small)
            }
        }
    }

    private func follow(_ id: UUID) {
        guard id != current else { return }
        if id == reference.id { path.removeAll() }
        else if let seen = path.firstIndex(of: id) { path.removeSubrange((seen + 1)...) }
        else { path.append(id) }
    }

    private func openTopic(_ name: String) {
        guard book.canNavigate else { topicHint = true; return }
        dismiss()
        book.select(.topic(name), retainingSource: true)
    }
}

private struct ReferenceDate: View {
    let entry: JournalEntry
    var query = ""
    var body: some View {
        HStack(spacing: JournalStyle.Space.small) {
            if let mood = entry.mood { Text(mood).accessibilityLabel(JournalMood.label(mood)) }
            Text(verbatim: entry.day)
                .foregroundStyle(!query.isEmpty && entry.day.contains(query) ? Color.leaf : .quiet)
            Text(verbatim: entry.sourceID == nil ? JournalDate.clock(entry.createdAt) : "Logseq")
            if entry.isStarred { Image(systemName: JournalIcon.starred).foregroundStyle(Color.sunshine) }
        }
        .font(JournalStyle.TypeStyle.caption).monospacedDigit().foregroundStyle(Color.quiet)
    }
}

private func referenceSummary(_ entry: JournalEntry) -> String {
    if entry.text.isEmpty { return entry.mediaSummary }
    return summaryText(String(entry.text.prefix(240)))
}

private func summaryText(_ source: String) -> String {
    let blocks = MarkdownPreview.blocks(source).map { block in
        if case .task(let done) = block.kind { return (done ? "已完成 " : "待办 ") + block.text }
        return block.text
    }
    let visible = String(MarkdownInline.render(blocks.joined(separator: " · ")).characters)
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
    var query = ""
    let open: () -> Void
    @State private var match: AttributedString?

    var body: some View {
        Button(action: open) {
            HStack(spacing: JournalStyle.Space.medium) {
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    if let entry {
                        ReferenceDate(entry: entry, query: query)
                        Text(match ?? AttributedString(referenceSummary(entry)))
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
        .task(id: query) {
            guard !query.isEmpty, let entry, !entry.day.contains(query) else { return }
            let result = await matchedSummary(entry.text, query: query)
            if !Task.isCancelled { match = result }
        }
    }
}

/// Search only visible rows, off the UI thread. A hit near the end of a long
/// entry should be recognizable without rendering the entire Markdown file.
private func matchedSummary(_ text: String, query: String) async -> AttributedString? {
    guard let first = query.split(whereSeparator: \.isWhitespace).first,
          let hit = text.localizedStandardRange(of: String(first)), !Task.isCancelled else { return nil }
    let start = text[..<hit.lowerBound].suffix(120).startIndex
    let clip = String(text[start...].prefix(360))
    let plain = summaryText(clip)
    guard let visible = plain.localizedStandardRange(of: String(first)) else { return nil }
    let prefix = plain[..<visible.lowerBound].suffix(12)
    let clipped = start != text.startIndex || prefix.startIndex != plain.startIndex
    var result = AttributedString((clipped ? "…" : "") + prefix)
    var highlight = AttributedString(plain[visible])
    highlight[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Color.selection
    highlight[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.leaf
    result += highlight
    result += AttributedString(plain[visible.upperBound...].prefix(160))
    return result
}
