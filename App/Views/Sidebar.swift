import SwiftUI
import JournalCore

struct Sidebar: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @State private var calendarOpen = false
    @AppStorage("topicsOpen") private var topicsOpen = true
    private static let topicBatchSize = 12
    @State private var topicLimit = Sidebar.topicBatchSize

    private var compact: Bool {
        #if os(macOS)
        book.sidebarHidden
        #else
        false
        #endif
    }

    private var journalSelected: Bool {
        guard book.activePage == .journal else { return false }
        switch book.feed {
        case .day, .topic: return compact
        default: return book.feed == .all
        }
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            header
            VStack(spacing: 0) {
                #if os(macOS)
                search
                #endif
                if compact {
                    // Fit every destination even at the Mac window's 535 pt
                    // minimum height. A scroller would shift the icons off axis.
                    VStack(spacing: JournalStyle.compactRowSpacing) { destinations }
                    Spacer(minLength: 0)
                } else {
                    navigation
                }
                row(JournalIcon.trash, "回收站", selected: selected(.trash)) { book.select(.trash) }
                separator
                footer
            }
            .disabled(book.editing != nil || book.savingBatch || book.composingText)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, JournalStyle.Space.regular)
        .padding(.bottom, JournalStyle.Space.medium)
        #if os(macOS)
        .padding(.top, JournalStyle.sidebarTop)
        .frame(width: compact ? JournalStyle.compactSidebar : JournalStyle.sidebar)
        .overlay(alignment: .trailing) { Color.hairline.frame(width: 1) }
        #else
        .padding(.top, 20)
        #endif
        .background(Color.panel.ignoresSafeArea())
    }

    private var navigation: some View {
        ViewThatFits(in: .vertical) {
            if !book.frequentTopics.isEmpty {
                // Keep navigation in reach while browsing long titles. Short
                // windows use one scroller for both sections instead.
                VStack(alignment: .leading, spacing: 2) {
                    destinations
                    separator
                    topicHeader
                    let room = JournalStyle.rowHeight * 3
                    ScrollView { topicRows.padding(.bottom, JournalStyle.Space.tight) }
                        .frame(minHeight: room, idealHeight: room, maxHeight: .infinity)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    destinations
                    separator
                    if book.frequentTopics.isEmpty {
                        CalendarPanel { book.select(.day($0)) }
                    } else {
                        topicHeader
                        topicRows
                    }
                }
                .padding(.bottom, JournalStyle.Space.tight)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }

    @ViewBuilder private var destinations: some View {
        row(JournalIcon.journal, "全部记录", selected: journalSelected,
            count: compact ? nil : book.entries.lazy.filter { $0.deletedAt == nil }.count) { book.select(.all) }
        row(JournalIcon.star, "星标记录", selected: selected(.starred)) { book.select(.starred) }
        if !book.unfiled.isEmpty || book.feed == .unfiled {
            row(JournalIcon.unfiled, "待整理", selected: selected(.unfiled),
                count: book.unfiled.count) { book.select(.unfiled) }
        }
        page(.todos, icon: JournalIcon.tasks, count: book.openTodos.count)
        row(JournalIcon.review, "一周回顾") { book.showWeek = true }
        separator
        page(.discovery, icon: JournalIcon.discovery)
        page(.graph, icon: JournalIcon.graph)
        page(.topics, icon: JournalIcon.tag, count: book.topics.count)
    }

    private var header: some View {
        HStack(spacing: JournalStyle.Space.small) {
            if !compact {
                Image("BananaMark").resizable().scaledToFit().frame(width: 35, height: 35).accessibilityHidden(true)
                Text("蕉记").font(.system(size: 21, weight: .semibold, design: .serif)).tracking(2)
                Spacer()
            }
            #if os(macOS)
            ToolButton(icon: JournalIcon.sidebar, label: compact ? "显示侧边栏" : "隐藏侧边栏", size: 17) {
                book.sidebarHidden.toggle()
            }
            .accessibilityIdentifier("sidebar-toggle")
            #else
            ToolButton(icon: JournalIcon.close, label: "关闭") { book.showSidebar = false }
            #endif
        }
        .frame(height: 36)
        .padding(.horizontal, compact ? 0 : 6)
        .padding(.bottom, compact ? JournalStyle.Space.small : JournalStyle.Space.regular)
    }

    #if os(macOS)
    @ViewBuilder private var search: some View {
        @Bindable var book = book
        if compact {
            row(JournalIcon.search, "搜索记录", selected: !book.query.isEmpty && book.activePage == .journal) {
                book.openPage(.journal)
                book.sidebarHidden = false
                book.showSearch = true
            }
            separator
        } else {
            JournalSearchField(title: "搜索记录", text: $book.query, focused: $searching, hint: "⌘F")
                .onChange(of: book.showSearch, initial: true) { searching = book.showSearch }
                .onChange(of: searching) {
                    if searching && book.activePage != .journal { book.openPage(.journal) }
                    book.showSearch = searching
                }
                .padding(.bottom, JournalStyle.Space.medium)
        }
    }
    #endif

    private var topicHeader: some View {
        HStack(spacing: JournalStyle.Space.tight) {
            Button {
                topicsOpen.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text("常用主题").font(JournalStyle.TypeStyle.caption)
                    Image(systemName: topicsOpen ? JournalIcon.expand : JournalIcon.forward)
                        .font(JournalStyle.menuChevron)
                    Spacer()
                }.frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.quiet)
            .accessibilityValue(topicsOpen ? "已展开" : "已收起")
            ToolButton(icon: JournalIcon.calendar, label: calendarOpen ? "收起日历" : "展开日历",
                       active: calendarOpen, size: 15) { calendarOpen.toggle() }
                .accessibilityIdentifier("sidebar.calendar")
                .popover(isPresented: $calendarOpen, arrowEdge: .leading) {
                    JournalCalendarPopover(isPresented: $calendarOpen)
                }
        }.padding(.leading, JournalStyle.Space.medium).padding(.trailing, 5)
    }

    @ViewBuilder private var topicRows: some View {
        if topicsOpen {
            LazyVStack(spacing: 2) {
                ForEach(book.frequentTopics.prefix(topicLimit), id: \.self) { name in
                    row(book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link, name,
                        selected: selected(.topic(name)), count: book.topics[name], wraps: true) {
                        book.select(.topic(name))
                    }
                }
                if topicLimit < book.frequentTopics.count {
                    let remaining = book.frequentTopics.count - topicLimit
                    row(JournalIcon.expand, "显示更多", count: remaining) {
                        topicLimit += Self.topicBatchSize
                    }
                    .accessibilityIdentifier("sidebar.topics.more")
                    .accessibilityValue("还有 \(remaining) 个主题")
                }
            }
        }
    }

    private var syncStatus: String {
        if book.syncIssue != nil { return "同步异常" }
        if book.indexing { return "更新索引…" }
        if book.syncing { return "同步中…" }
        return book.mode.rawValue
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if !compact {
                Button { book.showSettings = true } label: {
                    HStack(spacing: JournalStyle.Space.small) {
                        if book.syncIssue == nil && (book.indexing || book.syncing) {
                            ProgressView().controlSize(.small).frame(width: 20)
                        } else {
                            Image(systemName: book.syncIssue != nil ? JournalIcon.cloudAlert :
                                    book.mode == .local ? JournalIcon.local : JournalIcon.cloudBackup)
                                .font(.system(size: 16)).foregroundStyle(book.syncIssue == nil ? Color.quiet : .orange)
                        }
                        Text(syncStatus).font(JournalStyle.TypeStyle.label)
                    }
                }.buttonStyle(.plain).help("查看存储与同步设置")
                Spacer()
            }
            ToolButton(icon: JournalIcon.settings, label: "设置与导入") { book.showSettings = true }
                .accessibilityValue(syncStatus)
                .overlay(alignment: .topTrailing) {
                    if compact && book.syncIssue != nil {
                        Circle().fill(.orange).frame(width: 6, height: 6).padding(2).allowsHitTesting(false)
                    }
                }
        }.padding(.leading, compact ? 0 : 10).foregroundStyle(Color.quiet)
    }

    private var separator: some View {
        Rectangle().fill(Color.hairline).frame(height: 1)
            .padding(.vertical, compact ? 5 : 7).padding(.horizontal, 6)
    }

    private func selected(_ feed: Feed) -> Bool {
        book.activePage == .journal && book.feed == feed
    }

    private func page(_ page: JournalPage, icon: String, count: Int? = nil) -> some View {
        row(icon, page.rawValue, selected: book.activePage == page, count: count) { book.openPage(page) }
    }

    private func row(_ icon: String, _ name: String, selected: Bool = false,
                     count: Int? = nil, wraps: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: wraps ? .firstTextBaseline : .center,
                   spacing: wraps ? JournalStyle.Space.small : JournalStyle.Space.medium) {
                Image(systemName: icon).font(.system(size: compact ? 17 : 16, weight: .medium))
                    .frame(width: 19).foregroundStyle(selected ? Color.leaf : Color.quiet)
                if !compact {
                    Text(verbatim: name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .lineLimit(wraps ? nil : 1)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: wraps)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let count {
                        Text(String(count)).monospacedDigit().font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                            .fixedSize()
                    }
                }
            }
            .padding(.vertical, wraps ? JournalStyle.Space.small : 0)
            .padding(.horizontal, compact ? 0 : JournalStyle.Space.medium)
            .frame(maxWidth: .infinity, minHeight: compact ? JournalStyle.compactRowHeight : JournalStyle.rowHeight)
            .foregroundStyle(selected ? Color.leaf : .ink)
            .background(selected ? Color.selection : .clear, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).journalHover(.paper).help(name)
        .accessibilityLabel(name)
        .accessibilityValue(count.map(String.init) ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
