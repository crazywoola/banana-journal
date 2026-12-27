import SwiftUI
import JournalCore

struct Sidebar: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @AppStorage("calendarOpen") private var calendarOpen = false
    @AppStorage("topicsOpen") private var topicsOpen = true

    private var compact: Bool {
        #if os(macOS)
        book.sidebarHidden
        #else
        false
        #endif
    }

    private var showsCalendar: Bool { calendarOpen || book.frequentTopics.isEmpty }

    private var navigationHeight: CGFloat {
        #if os(macOS)
        if compact { return JournalStyle.compactRowHeight }
        if showsCalendar { return JournalStyle.tool }
        #endif
        return JournalStyle.rowHeight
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
                    GeometryReader { viewport in
                        ScrollViewReader { scroller in
                            ScrollView {
                                VStack(alignment: .leading, spacing: showsCalendar || viewport.size.height < 320 ? 0 : 2) {
                                    destinations
                                    separator
                                    favoriteTopics
                                }
                                .padding(.bottom, JournalStyle.Space.tight)
                                .journalScrollContent()
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollIndicators(.hidden)
                            .onChange(of: calendarOpen) {
                                if calendarOpen { scroller.scrollTo("sidebar.calendar", anchor: .bottom) }
                            }
                        }
                    }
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

    @ViewBuilder private var destinations: some View {
        row(JournalIcon.journal, "全部记录", selected: journalSelected,
            count: compact ? nil : book.entries.lazy.filter { $0.deletedAt == nil }.count) { book.select(.all) }
        row(JournalIcon.star, "星标记录", selected: selected(.starred)) { book.select(.starred) }
        if !book.unfiled.isEmpty || book.feed == .unfiled {
            row(JournalIcon.unfiled, "待整理", selected: selected(.unfiled),
                count: book.unfiled.count) { book.select(.unfiled) }
        }
        if !book.tasks.isEmpty || book.feed == .tasks {
            row(JournalIcon.tasks, "待办事项", selected: selected(.tasks),
                count: book.tasks.count) { book.select(.tasks) }
        }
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

    @ViewBuilder private var favoriteTopics: some View {
        if !book.frequentTopics.isEmpty {
            HStack(spacing: JournalStyle.Space.tight) {
                Button {
                    if calendarOpen { calendarOpen = false } else { topicsOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("常用主题").font(JournalStyle.TypeStyle.caption)
                        Image(systemName: !calendarOpen && topicsOpen ? JournalIcon.expand : JournalIcon.forward)
                            .font(JournalStyle.menuChevron)
                        Spacer()
                    }.frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(calendarOpen ? Color.hint : Color.quiet)
                .accessibilityValue(!calendarOpen && topicsOpen ? "已展开" : "已收起")
                ToolButton(icon: JournalIcon.calendar, label: calendarOpen ? "收起日历" : "展开日历",
                           active: calendarOpen, size: 15) { calendarOpen.toggle() }
            }.padding(.leading, JournalStyle.Space.medium).padding(.trailing, 5)
            if !calendarOpen && topicsOpen {
                ForEach(book.frequentTopics, id: \.self) { name in
                    row(book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link, name,
                        selected: selected(.topic(name)), count: book.topics[name]) { book.select(.topic(name)) }
                }
            }
        }
        if showsCalendar {
            CalendarPanel { book.select(.day($0)) }.id("sidebar.calendar")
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
                     count: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: JournalStyle.Space.medium) {
                Image(systemName: icon).font(.system(size: compact ? 17 : 16, weight: .medium))
                    .frame(width: 19).foregroundStyle(selected ? Color.leaf : Color.quiet)
                if !compact {
                    Text(verbatim: name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let count {
                        Text(String(count)).monospacedDigit().font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    }
                }
            }
            .padding(.horizontal, compact ? 0 : JournalStyle.Space.medium)
            .frame(maxWidth: .infinity, minHeight: navigationHeight)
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
