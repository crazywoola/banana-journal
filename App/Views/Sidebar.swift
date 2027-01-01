import SwiftUI
import JournalCore

#if os(macOS)
/// Constrain the visible width to this window without overwriting the user's
/// preferred width when a window shrinks, the rail collapses, or writing starts.
struct ResizableSidebar: View {
    @Environment(Notebook.self) private var book
    @AppStorage("sidebarWidth") private var preferred = Double(JournalStyle.sidebar)
    @State private var drag: CGFloat?
    @State private var hovering = false
    let windowWidth: CGFloat

    private func constrained(_ value: CGFloat) -> CGFloat {
        let limits = JournalStyle.sidebarLimits
        let available = windowWidth - JournalStyle.sidebarDetailMinimum
        return max(limits.lowerBound, min(value.rounded(), limits.upperBound, available))
    }

    private var restingWidth: CGFloat { constrained(preferred.isFinite ? preferred : JournalStyle.sidebar) }

    var body: some View {
        let width = constrained(restingWidth + (drag ?? 0))
        Sidebar()
            .frame(width: book.sidebarHidden ? JournalStyle.compactSidebar : width)
            .overlay(alignment: .trailing) {
                if book.sidebarHidden {
                    Color.hairline.frame(width: 1)
                } else {
                    handle(width: width)
                }
            }
    }

    private func handle(width: CGFloat) -> some View {
        let active = hovering || drag != nil
        return Rectangle().fill(active ? Color.leaf.opacity(0.69) : Color.hairline)
            .frame(width: active ? 2 : 1)
            .frame(width: JournalStyle.sidebarHandle, alignment: .trailing)
            .overlay {
                SidebarDivider(offset: $drag, resize: { preferred = constrained(restingWidth + $0) },
                               reset: { preferred = JournalStyle.sidebar })
            }
            .onHover { hovering = $0 }
            .onDisappear { hovering = false; drag = nil }
            .help("拖动调整侧边栏宽度，双击恢复默认")
            .accessibilityElement()
            .accessibilityIdentifier("sidebar.resize")
            .accessibilityLabel("侧边栏宽度")
            .accessibilityValue("\(Int(width)) 点")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: preferred = constrained(width + JournalStyle.Space.regular)
                case .decrement: preferred = constrained(width - JournalStyle.Space.regular)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "恢复默认宽度") { preferred = JournalStyle.sidebar }
    }
}

/// AppKit owns cursor transitions, including when the divider disappears.
private struct SidebarDivider: NSViewRepresentable {
    @Binding var offset: CGFloat?
    let resize: (CGFloat) -> Void
    let reset: () -> Void

    final class DividerView: NSView {
        var actions: SidebarDivider?
        private var start: CGFloat?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            if #available(macOS 15, *) {
                addCursorRect(bounds, cursor: .columnResize)
            } else {
                addCursorRect(bounds, cursor: .resizeLeftRight)
            }
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { actions?.reset(); start = nil }
            else { start = event.locationInWindow.x }
        }

        override func mouseDragged(with event: NSEvent) {
            if let start { actions?.offset = event.locationInWindow.x - start }
        }

        override func mouseUp(with event: NSEvent) {
            if let start, actions?.offset != nil {
                actions?.resize(event.locationInWindow.x - start)
            }
            actions?.offset = nil
            start = nil
        }
    }

    func makeNSView(context: Context) -> DividerView { DividerView() }
    func updateNSView(_ view: DividerView, context: Context) { view.actions = self }
}
#endif

struct Sidebar: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @State private var calendarOpen = false
    @AppStorage("topicsOpen") private var topicsOpen = true
    private static let topicBatchSize = 12
    private static let iconWidth: CGFloat = 19
    private static let toolInset: CGFloat = 6
    @State private var topicLimit = Sidebar.topicBatchSize
    @State private var shortWindow = false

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
        case .day: return compact && !book.frequentTopics.isEmpty
        case .topic: return compact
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
                    VStack(spacing: shortWindow ? 1 : JournalStyle.compactRowSpacing) {
                        destinations
                        if book.frequentTopics.isEmpty { calendarButton }
                    }
                    Spacer(minLength: 0)
                } else {
                    navigation
                    separator
                }
                row(JournalIcon.trash, "回收站", selected: selected(.trash)) { book.select(.trash) }
                if compact { separator }
                footer
            }
            .disabled(book.editing != nil || book.savingBatch || book.composingText)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, compact ? JournalStyle.Space.regular : JournalStyle.sidebarInset)
        .padding(.bottom, shortWindow ? JournalStyle.Space.small : JournalStyle.Space.medium)
        #if os(macOS)
        .padding(.top, JournalStyle.sidebarTop)
        .onGeometryChange(for: Bool.self) { $0.size.height < 610 } action: { shortWindow = $0 }
        #else
        .padding(.top, JournalStyle.sheetInset)
        #endif
        .background(Color.panel.ignoresSafeArea())
    }

    private var navigation: some View {
        ViewThatFits(in: .vertical) {
            if book.frequentTopics.isEmpty {
                // Leave room for a six-week month, so browsing never changes
                // the layout or obscures the last week behind the footer.
                VStack(spacing: 0) {
                    destinations
                    separator
                    CalendarPanel { book.select(.day($0)) }
                        .frame(height: calendarHeight, alignment: .top)
                        .padding(.bottom, JournalStyle.Space.tight)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                VStack(spacing: 0) {
                    destinations
                    calendarButton
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // Keep navigation in reach while browsing long titles. Short
                // windows use one scroller for both sections instead.
                VStack(alignment: .leading, spacing: 2) {
                    destinations
                    separator
                    topicHeader
                    let room = JournalStyle.sidebarTopicHeight * (shortWindow ? 1 : 3) + JournalStyle.Space.tight
                    ScrollView { topicRows }
                        .padding(.bottom, JournalStyle.Space.tight)
                        // Let ViewThatFits budget the rows, then give the footer
                        // priority while crossing between compact and full heights.
                        .frame(minHeight: 0, idealHeight: room, maxHeight: .infinity)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    destinations
                    if book.frequentTopics.isEmpty {
                        calendarButton
                    } else {
                        separator
                        topicHeader
                        topicRows
                    }
                }
            }
            .padding(.bottom, JournalStyle.Space.tight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }

    private var calendarHeight: CGFloat {
        let metrics = JournalStyle.CalendarMetrics.inline
        return JournalStyle.tool + JournalStyle.Space.small + metrics.diameter
            + JournalStyle.Space.tight + 6 * metrics.rowHeight
    }

    private var calendarButton: some View {
        row(JournalIcon.calendar, "日历", selected: book.activePage == .journal && book.feed.day != nil) {
            calendarOpen.toggle()
        }
        .accessibilityIdentifier("sidebar.calendar")
        .accessibilityHint("展开日历，按日期查看记录")
        .popover(isPresented: $calendarOpen, arrowEdge: .leading) {
            JournalCalendarPopover(isPresented: $calendarOpen)
        }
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
        page(.roam, icon: JournalIcon.roam)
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
        .padding(.horizontal, compact ? 0 : Self.toolInset)
        .padding(.bottom, compact || shortWindow ? JournalStyle.Space.small : JournalStyle.Space.regular)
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
                .padding(.bottom, shortWindow ? JournalStyle.Space.small : JournalStyle.Space.medium)
        }
    }
    #endif

    private var topicHeader: some View {
        HStack(spacing: JournalStyle.Space.tight) {
            Button {
                topicsOpen.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text("常用主题").font(JournalStyle.TypeStyle.label)
                    Image(systemName: topicsOpen ? JournalIcon.expand : JournalIcon.forward)
                        .font(JournalStyle.menuChevron)
                    Spacer()
                }
                .padding(.leading, JournalStyle.Space.medium)
                .frame(minHeight: JournalStyle.tool)
            }
            .buttonStyle(JournalActionStyle()).foregroundStyle(Color.quiet)
            .accessibilityValue(topicsOpen ? "已展开" : "已收起")
            ToolButton(icon: JournalIcon.calendar, label: calendarOpen ? "收起日历" : "展开日历",
                       active: calendarOpen, size: 15) { calendarOpen.toggle() }
                .accessibilityIdentifier("sidebar.calendar")
                .popover(isPresented: $calendarOpen, arrowEdge: .leading) {
                    JournalCalendarPopover(isPresented: $calendarOpen)
                }
        }.padding(.trailing, Self.toolInset)
    }

    @ViewBuilder private var topicRows: some View {
        if topicsOpen {
            LazyVStack(spacing: 2) {
                ForEach(book.frequentTopics.prefix(topicLimit), id: \.self) { name in
                    row(book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link, name,
                        selected: selected(.topic(name)), count: book.topics[name], topic: true) {
                        book.select(.topic(name))
                    }
                }
                if topicLimit < book.frequentTopics.count {
                    let remaining = book.frequentTopics.count - topicLimit
                    Button {
                        topicLimit += Self.topicBatchSize
                    } label: {
                        HStack(spacing: JournalStyle.Space.small) {
                            Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                                .frame(width: Self.iconWidth)
                            Text("再显示 \(min(remaining, Self.topicBatchSize)) 个主题")
                                .font(JournalStyle.TypeStyle.label)
                        }
                        .foregroundStyle(Color.quiet)
                        .padding(.horizontal, JournalStyle.Space.medium)
                        .frame(maxWidth: .infinity, minHeight: JournalStyle.sidebarTopicHeight, alignment: .leading)
                    }
                    .buttonStyle(JournalActionStyle())
                    .accessibilityIdentifier("sidebar.topics.more")
                    .accessibilityLabel("显示更多")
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
                            ProgressView().controlSize(.small).frame(width: Self.iconWidth)
                        } else {
                            Image(systemName: book.syncIssue != nil ? JournalIcon.cloudAlert :
                                    book.mode == .local ? JournalIcon.local : JournalIcon.cloudBackup)
                                .font(.system(size: 16)).frame(width: Self.iconWidth)
                                .foregroundStyle(book.syncIssue == nil ? Color.quiet : .orange)
                        }
                        Text(syncStatus).font(JournalStyle.TypeStyle.label)
                    }
                    .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: JournalStyle.tool)
                }.buttonStyle(JournalActionStyle()).help("查看存储与同步设置")
                Spacer()
            }
            ToolButton(icon: JournalIcon.settings, label: "设置与导入") { book.showSettings = true }
                .accessibilityValue(syncStatus)
                .overlay(alignment: .topTrailing) {
                    if compact && book.syncIssue != nil {
                        Circle().fill(.orange).frame(width: 6, height: 6).padding(2).allowsHitTesting(false)
                    }
                }
        }.padding(.trailing, compact ? 0 : Self.toolInset).foregroundStyle(Color.quiet)
    }

    private var separator: some View {
        Rectangle().fill(Color.hairline).frame(height: 1)
            .padding(.vertical, compact || shortWindow ? 5 : 7).padding(.horizontal, 6)
    }

    private func selected(_ feed: Feed) -> Bool {
        book.activePage == .journal && book.feed == feed
    }

    private func page(_ page: JournalPage, icon: String, count: Int? = nil) -> some View {
        row(icon, page.rawValue, selected: book.activePage == page, count: count) { book.openPage(page) }
    }

    private func row(_ icon: String, _ name: String, selected: Bool = false,
                     count: Int? = nil, topic: Bool = false, action: @escaping () -> Void) -> some View {
        let navigationHeight = compact ? JournalStyle.compactRowHeight : JournalStyle.rowHeight
        let height = topic ? JournalStyle.sidebarTopicHeight : navigationHeight
        let iconSize: CGFloat = topic ? 13 : (compact ? 17 : 16)
        #if os(macOS)
        let minimum = topic ? height : JournalStyle.tool - JournalStyle.Space.tight
        let wraps = false
        #else
        let minimum = height
        let wraps = topic
        #endif
        return Button(action: action) {
            HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: JournalStyle.Space.small) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .medium))
                    .frame(width: Self.iconWidth).foregroundStyle(selected ? Color.leaf : Color.quiet)
                if !compact {
                    Text(verbatim: name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .lineLimit(wraps ? 2 : 1)
                        .truncationMode(topic && !wraps ? .middle : .tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: wraps)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let count, !topic || count > 1 {
                        Text(String(count)).monospacedDigit().font(JournalStyle.TypeStyle.caption)
                            .foregroundStyle(selected ? Color.leaf : Color.quiet)
                            .fixedSize()
                    }
                }
            }
            .padding(.vertical, wraps ? JournalStyle.Space.small : 0)
            .padding(.horizontal, compact ? 0 : JournalStyle.Space.medium)
            .frame(maxWidth: .infinity, minHeight: minimum, idealHeight: wraps ? nil : minimum,
                   maxHeight: wraps ? nil : height)
            .foregroundStyle(selected ? Color.leaf : .ink)
        }
        .buttonStyle(JournalActionStyle(selected: selected)).help(name)
        .accessibilityLabel(name)
        .accessibilityValue(count.map(String.init) ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
