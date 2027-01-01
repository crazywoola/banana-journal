import SwiftUI
import JournalCore

struct EntryRow: View {
    @Environment(Notebook.self) private var book
    let entry: JournalEntry
    private let browseTopic: ((String) -> Void)?
    @State private var focus = false
    @State private var expanded = false
    @State private var organizing = false
    @State private var insights = false
    @State private var outline: JournalEntry?
    @State private var sharing = false
    @State private var reference: JournalReference?

    init(entry: JournalEntry, expanded: Bool = false, browseTopic: ((String) -> Void)? = nil) {
        self.entry = entry
        self.browseTopic = browseTopic
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        if book.editing == entry.id {
            // SwiftUI may read a binding for one more frame after the edit is closed.
            let edit = Binding<JournalEntry>(get: {
                guard let active = book.draft.edit, active.id == entry.id else { return entry }
                return active
            }, set: { value in
                if book.editing == entry.id { book.draft.edit = value }
            })
            Composer(text: edit.text, mood: edit.mood, media: edit.media, focused: $focus, editing: true, cancel: finish) {
                let current = edit.wrappedValue
                if book.change(entry.id, {
                    $0.text = current.text
                    $0.mood = current.mood
                    $0.media = current.media
                }) { finish() }
            }
        } else {
            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                HStack(spacing: 0) {
                    Group {
                        if let mood = entry.mood {
                            Text(mood).font(.system(size: 19)).accessibilityLabel(JournalMood.label(mood))
                        } else {
                            Circle().fill(Color.honey).frame(width: 8, height: 8).accessibilityHidden(true)
                        }
                    }
                    .frame(width: 24, height: 24)
                    let time = entry.sourceID != nil ? "Logseq" : JournalDate.clock(entry.createdAt)
                    ViewThatFits(in: .horizontal) {
                        if browseTopic != nil {
                            Text(verbatim: "\(entry.day)  ·  \(time)").fixedSize()
                        }
                        Text(verbatim: browseTopic == nil ? time : entry.day)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.quiet)
                    .padding(.leading, JournalStyle.Space.small)
                    if let removed = entry.deletedAt {
                        let day = CalendarDay.key(removed)
                        let date = day == book.today ? "今天" : JournalDate.heading(removed, year: day.prefix(4) != book.today.prefix(4))
                        Text("·  \(date)移入")
                            .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                            .padding(.leading, JournalStyle.Space.small).lineLimit(1)
                    }
                    Spacer(minLength: JournalStyle.Space.tight)
                    HStack(spacing: JournalStyle.Space.tight) { controls }.fixedSize()
                }
                let isLong = entry.text.utf8.count > 3000 || entry.text.prefix(2000).filter(\.isNewline).count > 14
                let clipped = !expanded && isLong
                if !entry.text.isEmpty {
                    MarkdownBody(text: clipped ? excerpt : entry.text, onTopic: browseTopic ?? { book.select(.topic($0), retainingSource: true) },
                                 onReference: openReference, onToggleTask: entry.deletedAt != nil || book.readOnly ? nil : { line in
                        if book.editing == nil {
                            book.change(entry.id) { $0.text = MarkdownPreview.togglingTask(in: $0.text, line: line) }
                        }
                    })
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { edit() })
                }
                if isLong {
                    HStack(spacing: JournalStyle.Space.small) {
                        Button { expanded.toggle() } label: {
                            Text(expanded ? "收起" : "展开全文")
                                .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                        }
                        if entry.deletedAt == nil {
                            Button { outline = entry } label: {
                                Label("AI 整理", systemImage: JournalIcon.organizeAI)
                                    .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                            }
                            .accessibilityIdentifier("entry.organize-ai")
                        }
                    }
                    .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                    .buttonStyle(JournalActionStyle()).padding(.leading, -JournalStyle.Space.small)
                }
                if !entry.media.isEmpty { JournalMediaView(media: entry.media) }
                if entry.deletedAt == nil { EntryReferenceStrip(id: entry.id, open: openReference) }
            }
            // Match the composer's text origin when switching into inline editing.
            .padding(.horizontal, JournalStyle.Space.regular)
            .padding(.top, JournalStyle.Space.small).padding(.bottom, JournalStyle.Space.regular)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.hairline.opacity(0.65)).frame(height: 1).allowsHitTesting(false)
            }
            .contextMenu { actions }
            .sheet(isPresented: $organizing) { OrganizePanel(entry: entry) }
            .sheet(item: $outline) { LongRecordPanel(entry: $0) }
            .sheet(isPresented: $insights) { InsightPanel(entry: entry) }
            .sheet(isPresented: $sharing) { MemoCard(entry: entry) }
            .sheet(item: $reference) { EntryReferenceReader(reference: $0) }
            .disabled(book.editing != nil)
        }
    }

    private var excerpt: String {
        entry.text.prefix(740).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix(10).joined(separator: "\n") + "…"
    }

    @ViewBuilder private var controls: some View {
        if entry.deletedAt == nil {
            ToolButton(icon: JournalIcon.organize, label: "整理建议") { organizing = true }
            ToolButton(icon: JournalIcon.edit, label: "行内编辑", action: edit)
            Button { book.change(entry.id) { $0.isStarred.toggle() } } label: {
                Image(systemName: entry.isStarred ? JournalIcon.starred : JournalIcon.star)
                    .foregroundStyle(entry.isStarred ? Color.sunshine : .quiet)
                    .frame(width: JournalStyle.tool, height: JournalStyle.tool)
            }.buttonStyle(JournalActionStyle()).font(.system(size: 15))
                .help(entry.isStarred ? "取消星标" : "星标").accessibilityLabel(entry.isStarred ? "取消星标" : "星标")
            Menu { actions } label: {
                JournalMenuIcon(icon: JournalIcon.more)
            }.quietMenu().help("更多操作").accessibilityLabel("更多操作")
        } else {
            Button("恢复记录", action: restore).disabled(book.readOnly)
                .buttonStyle(JournalButton(primary: false))
        }
    }

    @ViewBuilder private var actions: some View {
        if entry.deletedAt == nil {
            Button("分享卡片", systemImage: JournalIcon.shareCard) { sharing = true }
                .accessibilityIdentifier("entry.share-card")
            Button("行内编辑", systemImage: JournalIcon.edit, action: edit)
            Button("引用到草稿", systemImage: JournalIcon.reference) {
                book.quoteInDraft(entry.id)
                if browseTopic != nil { book.message = "已引用到日记草稿" }
            }
                .disabled(!book.canNavigate || book.readOnly)
            Button("复制引用", systemImage: JournalIcon.link) {
                Clipboard.copy(JournalReference.markdown(for: entry))
                book.message = "引用链接已复制"
            }
            Button("AI 整理", systemImage: JournalIcon.organizeAI) { outline = entry }
                .disabled(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("关联洞察", systemImage: JournalIcon.insights) { insights = true }
                .disabled(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("复制 Markdown", systemImage: JournalIcon.copy) { Clipboard.copy(entry.markdownWithMedia) }
            Divider()
            Button("移至回收站", systemImage: JournalIcon.trash, role: .destructive) {
                if book.change(entry.id, { $0.deletedAt = Date() }) {
                    book.message = "已移入回收站，随时可以恢复"
                }
            }
        } else {
            Button("恢复记录", action: restore).disabled(book.readOnly)
        }
    }

    private func restore() {
        if book.change(entry.id, { $0.deletedAt = nil }) {
            book.message = "已恢复到 \(entry.day) 的日记"
        }
    }

    private func openReference(_ id: UUID) { reference = JournalReference(id) }

    private func edit() {
        guard book.editing == nil, entry.deletedAt == nil else { return }
        book.startEditing(entry)
        focus = true
    }

    private func finish() {
        focus = false
        book.finishEditing()
    }
}

enum Clipboard {
    static func copy(_ value: String) {
        #if os(macOS)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(value, forType: .string)
        #else
        UIPasteboard.general.string = value
        #endif
    }
}
