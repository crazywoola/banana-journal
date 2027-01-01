import SwiftUI
import JournalCore

struct JournalHome: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @State private var calendar = false
    @State private var selectedTopic: String?
    @State private var topicFilter = TopicManager.Filter()
    @State private var topicPosition: String?
    @State private var roamSection = RoamSection.almanac
    @State private var sketch = SketchSession()
    @State private var graphTrail = GraphTrail()
    @State private var importNow = false

    var body: some View {
        @Bindable var book = book
        Group {
            if book.showSetup {
                LibrarySetup { importNow = true }
            } else {
                #if os(macOS)
                GeometryReader { window in
                    HStack(spacing: 0) {
                        if !book.writing { ResizableSidebar(windowWidth: window.size.width) }
                        mainColumn
                    }
                }
                #else
                mainColumn
                #endif
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        #if os(macOS)
        .ignoresSafeArea(.container, edges: .top)
        #else
        .sheet(isPresented: $book.showSidebar) {
            Sidebar().presentationBackground(Color.panel).presentationDragIndicator(.visible)
                .sheet(isPresented: $book.showSettings) { SettingsPanel(importNow: false) }
                .sheet(isPresented: $book.showWeek) { ReviewPanel() }
        }
        #endif
        .foregroundStyle(Color.ink)
        .onChange(of: book.graphSession) { graphTrail.clear() }
        .onChange(of: book.workspaceID) {
            roamSection = .almanac
            sketch = SketchSession()
        }
        .onChange(of: book.showSetup) {
            if !book.showSetup && importNow { book.showSettings = true }
        }
        .sheet(isPresented: Binding(get: { book.showSettings && !book.showSidebar },
                                   set: { book.showSettings = $0 }), onDismiss: { importNow = false }) {
            SettingsPanel(importNow: importNow)
        }
        .sheet(isPresented: Binding(get: { book.showWeek && !book.showSidebar },
                                   set: { book.showWeek = $0 })) { ReviewPanel() }
        .overlay(alignment: .bottom) {
            if let text = book.message {
                Text(text).font(JournalStyle.TypeStyle.body).multilineTextAlignment(.center)
                    .padding(.horizontal, JournalStyle.Space.regular).padding(.vertical, 10)
                    .background(Color.ink, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
                    .foregroundStyle(Color.paper).frame(maxWidth: JournalStyle.panelWidth)
                    .padding(JournalStyle.Space.regular).allowsHitTesting(false)
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { book.message = nil }
                    }
            }
        }
        .alert("蕉记", isPresented: Binding(get: { book.problem != nil }, set: { if !$0 { book.problem = nil } })) {
            Button("知道了") { book.problem = nil }
        } message: { Text(book.problem ?? "") }
    }

    @ViewBuilder private var mainColumn: some View {
        if book.activePage == .journal {
            VStack(spacing: 0) {
                if !book.writing {
                    #if os(iOS)
                    if book.showSearch || !readingFeed {
                        mobileBar.disabled(book.editing != nil || book.composingText)
                    } else {
                        feedHeader
                    }
                    #else
                    if readingFeed { feedHeader }
                    #endif
                }
                GeometryReader { viewport in
                    journal.environment(\.writingHeight, viewport.size.height)
                }
            }
            #if os(iOS)
            .journalEdgeBack(enabled: book.canNavigate && !book.showSearch && (readingFeed || book.feed.day != nil || book.fromRoam),
                             action: book.goBack)
            #endif
        } else {
            GeometryReader { bounds in
                workspace(width: bounds.size.width)
            }
        }
    }

    private var readingInset: CGFloat {
        #if os(macOS)
        JournalStyle.gutter + JournalStyle.Space.small
        #else
        JournalStyle.gutter
        #endif
    }

    // Keep writing controls out of the way when browsing a collection or searching.
    private var readingFeed: Bool {
        switch book.feed {
        case .all, .day: hasFilters
        default: true
        }
    }

    private var feedHeader: some View {
        let title: String
        switch book.feed {
        case .all: title = hasSearch ? "搜索结果" : "心情筛选"
        case .day(let date): title = JournalDate.label(date, today: book.today)
        default: title = book.feed.title
        }
        return pageHeader(title, back: "返回" + book.returnTitle, action: book.goBack) {
            if case .topic(let name) = book.feed, book.topicOrigin != .graph {
                ToolButton(icon: JournalIcon.graph, label: "查看主题图谱", size: 17) { book.openGraph(for: name) }
            }
            #if os(iOS)
            ToolButton(icon: JournalIcon.search, label: "搜索", size: 17) {
                book.focusEditor = false
                book.showSearch = true
            }
            #endif
            if book.feed != .trash && !book.readOnly {
                ToolButton(icon: JournalIcon.compose, label: book.draftVisible ? "收起草稿" : "写一条记录",
                           active: book.draftVisible, size: 17) {
                    book.draftVisible.toggle()
                    book.focusEditor = book.draftVisible
                    if book.draftVisible { book.jump += 1 }
                }
            }
        }
        .frame(maxWidth: JournalStyle.readingWidth)
        .padding(.horizontal, readingInset).padding(.top, JournalStyle.windowInset)
        .padding(.bottom, JournalStyle.Space.medium)
    }

    private func pageHeader<Actions: View>(_ title: String, back: String, action: @escaping () -> Void,
                                            @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            ToolButton(icon: JournalIcon.back, label: back, size: 17, action: action)
                .keyboardShortcut("[", modifiers: .command)
            Text(verbatim: title).font(JournalStyle.TypeStyle.heading).foregroundStyle(Color.ink)
                .lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8).help(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HStack(spacing: JournalStyle.Space.tight) {
                actions()
                #if os(iOS)
                ToolButton(icon: JournalIcon.sidebar, label: "打开侧边栏", size: 18) { book.showSidebar = true }
                #endif
            }.fixedSize()
        }
        .frame(minHeight: JournalStyle.actionHeight)
        .disabled(!book.canNavigate)
    }

    private func workspace(width: CGFloat) -> some View {
        @Bindable var book = book
        let inset = book.activePage == .topics && width < JournalStyle.topicSplit + 2 * JournalStyle.gutter
            ? JournalStyle.Space.regular : JournalStyle.gutter
        let detail = book.activePage == .topics && selectedTopic != nil &&
            width - 2 * inset < JournalStyle.topicBrowserSplit
        let readingColumn = book.activePage == .todos || book.activePage == .discovery
        let columnWidth: CGFloat = book.activePage == .roam ? JournalStyle.roamWidth :
            (readingColumn ? JournalStyle.readingWidth : .infinity)
        let back = {
            if detail { selectedTopic = nil } else { book.goBack() }
        }
        return VStack(spacing: JournalStyle.Space.regular) {
            pageHeader(detail ? "标签详情" : book.activePage.rawValue,
                       back: detail ? "返回标签列表" : "返回" + book.returnTitle, action: back) {}
            .frame(maxWidth: columnWidth)
            Group {
                switch book.activePage {
                case .topics:
                    TopicManager(filter: $topicFilter, selected: $selectedTopic, listPosition: $topicPosition)
                case .todos:
                    TodoPage()
                case .graph:
                    TopicGraphView(entries: book.entries, revision: book.libraryRevision, graphCenter: $book.graphCenter) { name in
                        book.select(.topic(name), retainingSource: true)
                    }
                    .environment(graphTrail)
                case .roam:
                    RoamPage(section: $roamSection, sketch: sketch)
                        .id(book.workspaceID)
                        .frame(maxWidth: columnWidth)
                        .frame(maxWidth: .infinity)
                case .discovery:
                    ScrollView {
                        DiscoveryPage()
                            .frame(maxWidth: JournalStyle.readingWidth)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, JournalStyle.Space.large)
                            .journalScrollContent()
                    }.scrollBounceBehavior(.basedOnSize)
                case .journal:
                    EmptyView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, readingColumn ? readingInset : inset)
        .padding(.top, JournalStyle.windowInset)
        .padding(.bottom, JournalStyle.Space.medium)
        #if os(iOS)
        .journalEdgeBack(enabled: book.canNavigate && !(book.activePage == .roam && roamSection == .sketch), action: back)
        #endif
    }

    #if os(iOS)
    private var mobileBar: some View {
        @Bindable var book = book
        return HStack(spacing: JournalStyle.Space.small) {
            if book.showSearch {
                JournalSearchField(title: "搜索记录", text: $book.query, focused: $searching)
                    .onAppear { searching = true }
                Button { searching = false; book.query = ""; book.showSearch = false } label: {
                    Text("取消").foregroundStyle(Color.leaf)
                        .frame(minWidth: JournalStyle.fieldHeight, minHeight: JournalStyle.fieldHeight)
                }
                .buttonStyle(JournalActionStyle()).fixedSize()
            } else {
                Button { book.showSidebar = true } label: {
                    HStack(spacing: 6) {
                        Image("BananaMark").resizable().frame(width: 33, height: 33)
                        Text("蕉记").font(.system(size: 19, weight: .bold)).lineLimit(1)
                        Image(systemName: JournalIcon.expand).font(JournalStyle.TypeStyle.caption)
                    }.frame(minHeight: JournalStyle.fieldHeight)
                }.buttonStyle(JournalActionStyle()).accessibilityLabel("打开侧边栏")
                Spacer(minLength: 0)
                ToolButton(icon: JournalIcon.search, label: "搜索", size: 18) { book.showSearch = true }
                ToolButton(icon: JournalIcon.discovery, label: "发现", size: 18) { book.openPage(.discovery) }
                ToolButton(icon: JournalIcon.graph, label: "知识图谱", size: 18) { book.openPage(.graph) }
                ToolButton(icon: JournalIcon.settings, label: "设置与导入", size: 18) { book.showSettings = true }
            }
        }.frame(maxWidth: JournalStyle.readingWidth, minHeight: 52, maxHeight: 52)
            .padding(.horizontal, readingInset)
    }
    #endif

    private var journal: some View {
        let results = book.writing ? book.entries.filter { $0.id == book.editing } : book.visible
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !book.writing && !readingFeed { dateBar.disabled(book.editing != nil || book.composingText) }
                    if book.readOnly {
                        Text("日记处于只读状态，已暂停同步。").foregroundStyle(.orange).padding()
                    } else if book.feed != .trash && book.editing == nil && (!readingFeed || book.writing || book.draftVisible) {
                        NewRecordComposer()
                            .padding(.top, readingFeed && !book.writing ? JournalStyle.Space.regular : 0)
                    }
                    if !book.writing && (!results.isEmpty || hasFilters || book.feed.day != nil) {
                        feedBar(results.count).disabled(book.editing != nil || book.composingText)
                    }
                    if results.isEmpty && book.searching && !book.writing {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(JournalStyle.Space.large)
                    } else if results.isEmpty && !book.writing {
                        emptyView
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                VStack(alignment: .leading, spacing: 0) {
                                    if !book.writing && book.feed.day == nil && (index == 0 || results[index - 1].day != item.day) {
                                        HStack(spacing: JournalStyle.Space.medium) {
                                            Text(JournalDate.label(item.day, today: book.today))
                                                .font(JournalStyle.TypeStyle.label)
                                                .foregroundStyle(Color.quiet)
                                            Rectangle().fill(Color.hairline).frame(height: 1)
                                        }.padding(.top, index == 0 ? 5 : 21).padding(.bottom, JournalStyle.Space.small)
                                    }
                                    EntryRow(entry: item)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: book.writing ? JournalStyle.writingWidth : JournalStyle.readingWidth)
                #if os(macOS)
                .padding(.horizontal, readingInset).padding(.top, book.writing || readingFeed ? 0 : 30)
                #else
                .padding(.horizontal, book.writing ? JournalStyle.Space.medium : readingInset).padding(.top, book.writing ? 0 : 4)
                #endif
                .padding(.bottom, book.writing ? 0 : 44)
                .frame(maxWidth: .infinity).id("top").journalScrollContent()
            }
            .scrollIndicators(book.writing ? .never : .automatic, axes: .vertical)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: book.writing) {
                if !book.writing, let editing = book.editing { scroller.scrollTo(editing, anchor: .center) }
                else { scroller.scrollTo("top", anchor: .top) }
            }
            .onChange(of: book.editing) { old, new in
                if let target = new ?? old { scroller.scrollTo(target, anchor: .center) }
            }
            .onAppear { if let editing = book.editing { scroller.scrollTo(editing, anchor: .center) } }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: book.jump) { scroller.scrollTo("top", anchor: .top) }
            .onChange(of: book.query) { scroller.scrollTo("top", anchor: .top) }
            .onChange(of: book.moodFilter) { scroller.scrollTo("top", anchor: .top) }
            .onChange(of: book.newestFirst) { scroller.scrollTo("top", anchor: .top) }
        }
    }

    private var hasSearch: Bool { !book.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasFilters: Bool { hasSearch || book.moodFilter != nil }

    private var dateBar: some View {
        let key = book.feed.day ?? book.today
        let date = CalendarDay.date(key) ?? Date()
        return HStack(alignment: .center, spacing: JournalStyle.Space.small) {
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    #if os(iOS)
                    book.focusEditor = false
                    searching = false
                    #endif
                    calendar.toggle()
                } label: {
                    HStack(alignment: .center, spacing: JournalStyle.Space.small) {
                        Text(JournalDate.heading(date, year: key.prefix(4) != book.today.prefix(4)))
                            .font(JournalStyle.TypeStyle.date)
                            .lineLimit(1).minimumScaleFactor(0.68).foregroundStyle(calendar ? Color.leaf : .ink)
                        Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                            .foregroundStyle(Color.hint).rotationEffect(.degrees(calendar ? 180 : 0))
                    }
                    .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                }.buttonStyle(JournalActionStyle(selected: calendar, radius: JournalStyle.Radius.row))
                    .padding(.leading, -JournalStyle.Space.small)
                    .help("选择日期").layoutPriority(1)
                    .accessibilityIdentifier("calendar.open")
                    .accessibilityHint("选择日期").accessibilityAddTraits(.isHeader)
                    .popover(isPresented: $calendar) {
                        JournalCalendarPopover(isPresented: $calendar)
                    }
                HStack(spacing: JournalStyle.Space.small) {
                    Text(JournalDate.weekday(date))
                    if book.feed != .all || book.fromRoam {
                        returnLink(book.returnTitle, action: book.goBack)
                    } else if !book.readOnly {
                        templates
                    }
                }
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .frame(minHeight: JournalStyle.tool)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            Image("Landscape").resizable().scaledToFit()
                .frame(maxWidth: 347, maxHeight: 116).accessibilityHidden(true).allowsHitTesting(false)
        }
        #if os(macOS)
        .frame(height: 116).padding(.bottom, 9)
        #else
        .frame(height: 87).padding(.bottom, JournalStyle.Space.medium)
        #endif
    }

    private func returnLink(_ target: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: JournalIcon.back).font(JournalStyle.menuChevron)
                Text("返回\(target)").lineLimit(1)
            }.padding(.horizontal, JournalStyle.Space.small)
                .frame(minHeight: JournalStyle.tool).contentShape(Rectangle())
        }.buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf).accessibilityLabel("返回\(target)")
    }

    private var templates: some View {
        Menu {
            Button("今天的小事", systemImage: JournalIcon.sun) { appendPrompt("今天最想留住的一刻是") }
            Button("想法卡片", systemImage: JournalIcon.idea) { appendPrompt("## 一个想法\n\n我的观察：\n\n为什么重要：\n\n还能和什么联系起来：") }
            Button("下一步行动", systemImage: JournalIcon.tasks) { appendPrompt("- [ ] ") }
            Divider()
            Button("一周回顾", systemImage: JournalIcon.review) { book.showWeek = true }
        } label: {
            JournalMenuLabel(title: "写作灵感", icon: JournalIcon.idea, iconColor: .sunshine)
        }.quietMenu().help("写作灵感与模板").accessibilityLabel("写作灵感与模板")
    }

    private func appendPrompt(_ value: String) {
        var draft = book.draft
        if !draft.text.isEmpty { draft.text += "\n\n" }
        draft.text += value
        if draft.day == nil { draft.day = book.feed.day ?? book.today }
        book.draft = draft
        book.focusEditor = true
    }

    private func feedBar(_ count: Int) -> some View {
        @Bindable var book = book
        return VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.small) {
                if readingFeed {
                    Text("\(count) 条记录").monospacedDigit().font(JournalStyle.TypeStyle.label)
                        .foregroundStyle(Color.quiet).lineLimit(1)
                    if book.searching && count > 0 { ProgressView().controlSize(.small) }
                } else {
                    Text(book.feed.title).font(JournalStyle.TypeStyle.section).foregroundStyle(Color.ink)
                        .lineLimit(1).accessibilityAddTraits(.isHeader)
                    JournalCount(value: count).fixedSize()
                }
                Spacer(minLength: 1)
                Menu {
                    Picker("按心情筛选", selection: $book.moodFilter) {
                        Text("全部心情").tag(nil as String?)
                        ForEach(JournalMood.all, id: \.emoji) { item in
                            Text(item.emoji + " " + item.name).tag(Optional(item.emoji))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    JournalMenuIcon(icon: JournalIcon.filter, active: book.moodFilter != nil)
                }
                .quietMenu(selected: book.moodFilter != nil).help("按心情筛选").accessibilityLabel("按心情筛选")
                .accessibilityValue(book.moodFilter.map(JournalMood.label) ?? "全部心情")
                Menu {
                    Picker("排列方式", selection: $book.newestFirst) {
                        Text("最新在前").tag(true)
                        Text("最早在前").tag(false)
                    }.pickerStyle(.inline)
                } label: {
                    JournalMenuLabel(title: book.newestFirst ? "最新在前" : "最早在前",
                                     icon: book.newestFirst ? JournalIcon.down : JournalIcon.up)
                }
                .quietMenu().fixedSize().help("排列方式")
            }
            if hasFilters {
                HStack(spacing: JournalStyle.Space.small) {
                    if hasSearch {
                        filterChip(book.query, icon: JournalIcon.search, label: "清除搜索条件") { book.query = "" }
                    }
                    if let mood = book.moodFilter {
                        filterChip(mood + " " + JournalMood.label(mood), label: "清除心情筛选") { book.moodFilter = nil }
                            .fixedSize()
                    }
                }
            }
        }
        .padding(.top, readingFeed && !book.draftVisible ? 0 :
                    (book.editing == nil ? JournalStyle.Space.large : 6))
        .padding(.bottom, JournalStyle.Space.medium)
    }

    private func filterChip(_ value: String, icon: String? = nil, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(verbatim: value).lineLimit(1).truncationMode(.middle)
                Image(systemName: JournalIcon.close).font(JournalStyle.menuChevron)
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
            .padding(.horizontal, 10).frame(minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle(selected: true, radius: JournalStyle.tool / 2))
        .accessibilityLabel(label).accessibilityValue(value).help(label)
    }

    @ViewBuilder private var starters: some View {
        starter(JournalIcon.sunrise, "今天的小事", "今天最想留住的一刻是")
        starter(JournalIcon.thought, "一个想法", "我突然想到，")
        starter(JournalIcon.circleCheck, "明天想做", "- [ ] ")
    }

    private func starter(_ icon: String, _ title: String, _ lead: String) -> some View {
        Button { appendPrompt(lead) } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }.font(JournalStyle.TypeStyle.label)
                .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: JournalStyle.actionHeight)
                .foregroundStyle(Color.leaf)
        }
        .buttonStyle(JournalActionStyle(radius: JournalStyle.actionHeight / 2))
        .background(Color.panel, in: Capsule())
    }

    private var emptyView: some View {
        let first = !book.readOnly && book.entries.isEmpty && book.feed == .all && !hasFilters
        return VStack(spacing: 11) {
            if first {
                Text("写下第一条记录").font(.system(size: 19, weight: .medium, design: .serif))
                Text("选一句开头，或直接在上面写。").foregroundStyle(Color.quiet)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) { starters }.fixedSize()
                    VStack(spacing: JournalStyle.Space.small) { starters }
                }.padding(.vertical, JournalStyle.Space.small)
                Button {
                    importNow = true
                    book.showSettings = true
                } label: {
                    Label("导入 Logseq 日记", systemImage: JournalIcon.importFile)
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                }.buttonStyle(JournalActionStyle())
            } else if hasFilters {
                JournalPageEmpty(title: "没有匹配的记录", detail: "换个关键词，或清除筛选再看看。",
                                 icon: JournalIcon.search, actionTitle: "清除筛选") {
                    book.query = ""
                    book.moodFilter = nil
                    book.showSearch = false
                }
            } else {
                switch book.feed {
                case .starred:
                    JournalPageEmpty(title: "还没有星标记录", detail: "点一下记录右上角的星星，以后就能在这里找到它。",
                                     icon: JournalIcon.star, actionTitle: "查看全部记录") { book.select(.all) }
                case .trash:
                    JournalPageEmpty(title: "回收站是空的", detail: "移到这里的记录可以恢复到原来的日期。", icon: JournalIcon.trash)
                case .unfiled:
                    JournalPageEmpty(title: "已经全部整理好了", detail: "没有标签或主题的记录会出现在这里。",
                                     icon: JournalIcon.unfiled, actionTitle: "查看全部记录") { book.select(.all) }
                case .topic:
                    JournalPageEmpty(title: "没有匹配的记录", detail: "这个主题可能已更名，或关联的记录已移到回收站。",
                                     icon: JournalIcon.tag, actionTitle: "查看标签") { book.openPage(.topics) }
                case .day, .all:
                    JournalPageEmpty(title: book.feed == .all ? "还没有记录" : "这一天还没有记录",
                                     detail: book.readOnly ? "当前日记为只读。" : "用上面的输入框记下一件小事。", icon: JournalIcon.file)
                }
            }
        }.font(JournalStyle.TypeStyle.body).frame(maxWidth: .infinity).padding(.top, JournalStyle.Space.large)
    }
}

#if os(iOS)
private extension View {
    // A short edge zone keeps horizontal drags on the graph and text selection
    // independent of page navigation. Vertical scrolls never pop a page.
    func journalEdgeBack(enabled: Bool, action: @escaping () -> Void) -> some View {
        contentShape(Rectangle()).simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let travel = drag.translation
            guard enabled, drag.startLocation.x <= 22, travel.width > 80,
                  travel.width > abs(travel.height) * 2 else { return }
            action()
        }, including: enabled ? .all : .subviews)
    }
}
#endif

// Isolate per-keystroke observation from the potentially large timeline.
private struct NewRecordComposer: View {
    @Environment(Notebook.self) private var book
    var body: some View {
        @Bindable var book = book
        Composer(text: Binding(get: { book.draft.text }, set: { value in
            var draft = book.draft
            if draft.text.isEmpty && draft.media.isEmpty { draft.day = book.feed.day ?? book.today }
            draft.text = value
            if value.isEmpty && draft.media.isEmpty { draft.day = nil }
            book.draft = draft
        }), mood: $book.draft.mood, media: Binding(get: { book.draft.media }, set: { items in
            var draft = book.draft
            if draft.day == nil && !items.isEmpty { draft.day = book.feed.day ?? book.today }
            draft.media = items
            if items.isEmpty && draft.text.isEmpty { draft.day = nil }
            book.draft = draft
        }), focused: $book.focusEditor, submit: book.post)
            .disabled(book.editing != nil)
    }
}
