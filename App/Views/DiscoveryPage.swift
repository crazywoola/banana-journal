import SwiftUI
import JournalCore

/// The parent owns scrolling and navigation. Only explicit picks open the request review sheet.
struct DiscoveryPage: View {
    @Environment(Notebook.self) private var book
    @State private var collection: Discovery?
    @State private var turn = 0
    @State private var reading: JournalEntry?
    @State private var insights: Discovery.Group?
    @State private var updating = false

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
            if let collection {
                if collection.groups.isEmpty {
                    empty(collection.entryCount)
                } else {
                    HStack(spacing: JournalStyle.Space.small) {
                        Label("本机推荐", systemImage: JournalIcon.privacy)
                            .foregroundStyle(Color.quiet).font(JournalStyle.TypeStyle.label)
                        if updating { ProgressView().controlSize(.small) }
                        Spacer()
                        if collection.groups.count > 1 {
                            Button {
                                turn += 1
                            } label: {
                                Label("换一组", systemImage: JournalIcon.shuffle)
                                    .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                                    .padding(.horizontal, JournalStyle.Space.small)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(JournalActionStyle())
                            .accessibilityIdentifier("discovery.shuffle")
                        }
                    }
                    .padding(.leading, JournalStyle.Space.small)
                    ForEach(collection.page(turn)) { group in
                        card(group)
                    }
                    .disabled(updating)
                }
            } else {
                ProgressView("正在本机查找关联…")
                    .frame(maxWidth: .infinity).padding(.vertical, 64)
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discovery.page")
        .task(id: book.libraryRevision) {
            let snapshot = book.entries
            updating = true
            let work = Task.detached(priority: .userInitiated) {
                try Discovery(entries: snapshot)
            }
            let loaded = await withTaskCancellationHandler {
                try? await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled else { return }
            collection = loaded
            updating = false
        }
        .sheet(item: $reading) { entry in original(entry) }
        .sheet(item: $insights) { group in InsightPanel(entries: group.entries) }
    }

    private func empty(_ count: Int) -> some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Image(systemName: JournalIcon.discovery)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Color.leaf)
                .frame(width: 68, height: 68).background(Color.selection, in: Circle())
            Text(count == 0 ? "写下第一条记录" : "再写一条，就能一起回看")
                .font(JournalStyle.TypeStyle.section)
            Text("有两条记录后，蕉记会在本机按主题、用词和心情寻找联系。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                .multilineTextAlignment(.center).lineSpacing(4)
                .frame(maxWidth: 320)
            Button("写记录") { book.compose() }.buttonStyle(JournalButton())
                .disabled(book.readOnly).padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(JournalStyle.Space.section)
        .accessibilityElement(children: .contain).accessibilityIdentifier("discovery.empty")
    }

    private func card(_ group: Discovery.Group) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: JournalStyle.Space.medium) {
                Image(systemName: group.icon(tags: book.taggedNames))
                    .foregroundStyle(Color.leaf).font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40).background(Color.selection, in: Circle())
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    Text(verbatim: group.heading)
                        .font(JournalStyle.TypeStyle.section).lineLimit(2)
                        .help(group.heading).accessibilityAddTraits(.isHeader)
                    Text(group.reason)
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, JournalStyle.Space.small)
            .padding(.bottom, JournalStyle.Space.regular)
            ForEach(group.entries) { entry in
                Rectangle().fill(Color.hairline).frame(height: 1)
                    .padding(.horizontal, JournalStyle.Space.small)
                HStack(alignment: .top, spacing: JournalStyle.Space.tight) {
                    Button { reading = entry } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                if let mood = entry.mood {
                                    Text(mood).font(.system(size: 15))
                                } else {
                                    Circle().fill(Color.honey).frame(width: 7, height: 7)
                                }
                                Text(entry.day).font(.system(size: 13, weight: .medium, design: .rounded))
                                Image(systemName: JournalIcon.forward).font(.system(size: 9, weight: .semibold))
                            }.foregroundStyle(Color.quiet)
                            Text(verbatim: entry.text.isEmpty ? entry.mediaSummary : String(entry.text.prefix(180)))
                                .font(.system(size: 15)).lineSpacing(4)
                                .multilineTextAlignment(.leading).lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, JournalStyle.Space.medium)
                        .padding(.horizontal, JournalStyle.Space.small)
                    }
                    .accessibilityLabel("查看 \(entry.day) 的原文，\(entry.text.isEmpty ? entry.mediaSummary : String(entry.text.prefix(40)))")
                    .help("查看原文")
                    .accessibilityIdentifier("discovery.entry")
                    Button { book.change(entry.id) { $0.isStarred.toggle() } } label: {
                        Image(systemName: entry.isStarred ? JournalIcon.starred : JournalIcon.star)
                            .font(.system(size: 16))
                            .foregroundStyle(entry.isStarred ? Color.sunshine : .quiet)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(book.readOnly || book.savingBatch)
                    .accessibilityLabel(entry.isStarred ? "取消星标" : "添加星标")
                    .help(entry.isStarred ? "取消星标" : "添加星标")
                    .accessibilityIdentifier("discovery.star")
                }
                .buttonStyle(JournalActionStyle())
                .padding(.vertical, JournalStyle.Space.tight)
            }
            HStack(spacing: JournalStyle.Space.small) {
                Text("发送前可调整选择")
                    .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                Spacer(minLength: 0)
                Button {
                    insights = group
                } label: {
                    Label("关联洞察", systemImage: JournalIcon.insights)
                }
                .buttonStyle(JournalButton(primary: false))
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("discovery.insights")
            }
            .padding(.horizontal, JournalStyle.Space.small)
            .padding(.top, JournalStyle.Space.small)
        }
        .padding(.horizontal, JournalStyle.Space.small)
        .padding(.vertical, JournalStyle.Space.regular)
        .paperSurface(radius: JournalStyle.Radius.card)
    }

    private func original(_ entry: JournalEntry) -> some View {
        VStack(spacing: 0) {
            JournalSheetHeader(title: entry.day) { reading = nil }
                .padding(.horizontal, JournalStyle.sheetInset).padding(.vertical, JournalStyle.Space.regular)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                    if !entry.text.isEmpty {
                        Text(verbatim: entry.text)
                            .font(.system(size: 16)).lineSpacing(5)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !entry.media.isEmpty { JournalMediaView(media: entry.media) }
                }
                .padding(.horizontal, JournalStyle.sheetInset).padding(.vertical, JournalStyle.Space.regular)
                .journalScrollContent()
            }
        }
        .sheetSize(520, 520)
        .background(Color.canvas).foregroundStyle(Color.ink)
        .accessibilityElement(children: .contain).accessibilityIdentifier("discovery.original")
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
}
