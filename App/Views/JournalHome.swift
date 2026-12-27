import SwiftUI
import JournalCore

struct JournalHome: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @State private var calendar = false
    @State private var selectedTopic: String?
    @State private var topicFilter = TopicManager.Filter()
    @State private var topicPosition: String?
    @State private var graphCenter: String?
    @State private var importNow = false

    var body: some View {
        @Bindable var book = book
        Group {
            if book.showSetup {
                LibrarySetup { importNow = true }
            } else {
                HStack(spacing: 0) {
                    #if os(macOS)
                    if !book.writing && !book.sidebarHidden {
                        Sidebar().frame(width: JournalStyle.sidebar)
                    }
                    #endif
                    if book.activePage == .journal {
                        VStack(spacing: 0) {
                            #if os(iOS)
                            if !book.writing { mobileBar.disabled(book.editing != nil) }
                            #endif
                            GeometryReader { viewport in
                                journal.environment(\.writingHeight, viewport.size.height)
                            }
                        }
                    } else {
                        GeometryReader { bounds in
                            workspace(width: bounds.size.width - 2 * JournalStyle.gutter)
                        }
                    }
                }
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        #if os(macOS)
        .ignoresSafeArea(.container, edges: .top)
        #else
        .sheet(isPresented: $book.showSidebar) {
            Sidebar().background(Color.panel)
                .sheet(isPresented: $book.showSettings) { SettingsPanel(importNow: false) }
                .sheet(isPresented: $book.showWeek) { ReviewPanel() }
        }
        #endif
        .foregroundStyle(Color.ink)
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
                Text(text).padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Color.ink, in: Capsule()).foregroundStyle(Color.paper)
                    .padding(.bottom, 25)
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

    private func workspace(width: CGFloat) -> some View {
        let detail = book.activePage == .topics && selectedTopic != nil && width < JournalStyle.topicSplit
        return VStack(spacing: JournalStyle.Space.regular) {
            HStack(spacing: JournalStyle.Space.medium) {
                #if os(macOS)
                if book.sidebarHidden {
                    ToolButton(icon: JournalIcon.sidebar, label: "显示侧边栏") { book.sidebarHidden = false }
                }
                #endif
                Button {
                    if detail { selectedTopic = nil } else { book.openPage(.journal) }
                } label: {
                    Label("返回", systemImage: JournalIcon.back)
                        .font(JournalStyle.TypeStyle.body)
                        .foregroundStyle(Color.leaf).frame(minHeight: JournalStyle.actionHeight)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(detail ? "返回标签列表" : "返回日记")
                    .help(detail ? "返回标签列表" : "返回日记")
                Rectangle().fill(Color.hairline).frame(width: 1, height: 20)
                Text(detail ? "标签详情" : book.activePage.rawValue).font(JournalStyle.TypeStyle.heading)
                    .lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Spacer()
                #if os(iOS)
                ToolButton(icon: JournalIcon.sidebar, label: "打开侧边栏", size: 18) { book.showSidebar = true }
                #endif
            }.disabled(!book.canNavigate)
            Group {
                switch book.activePage {
                case .topics:
                    TopicManager(filter: $topicFilter, selected: $selectedTopic, listPosition: $topicPosition)
                case .graph:
                    TopicGraphView(entries: book.entries, revision: book.libraryRevision, graphCenter: $graphCenter) { name in book.select(.topic(name)) }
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
        .padding(.horizontal, JournalStyle.gutter)
        .padding(.top, JournalStyle.windowInset)
        .padding(.bottom, JournalStyle.Space.medium)
    }

    #if os(iOS)
    private var mobileBar: some View {
        @Bindable var book = book
        return HStack(spacing: JournalStyle.Space.small) {
            if book.showSearch {
                HStack {
                    Image(systemName: JournalIcon.search)
                    TextField("搜索记录", text: $book.query).focused($searching)
                        .onAppear { searching = true }
                        .submitLabel(.search)
                }.padding(9).background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                Button("取消") { book.query = ""; book.showSearch = false }
            } else {
                Button { book.showSidebar = true } label: {
                    HStack(spacing: 6) {
                        Image("BananaMark").resizable().frame(width: 33, height: 33)
                        Text("蕉记").font(.system(size: 19, weight: .bold))
                        Image(systemName: JournalIcon.expand).font(JournalStyle.TypeStyle.caption)
                    }
                }.buttonStyle(.plain).accessibilityLabel("打开侧边栏")
                Spacer()
                ToolButton(icon: JournalIcon.search, label: "搜索", size: 18) { book.showSearch = true }
                ToolButton(icon: JournalIcon.discovery, label: "发现", size: 18) { book.openPage(.discovery) }
                ToolButton(icon: JournalIcon.graph, label: "知识图谱", size: 18) { book.openPage(.graph) }
                ToolButton(icon: JournalIcon.settings, label: "设置与导入", size: 18) { book.showSettings = true }
            }
        }.frame(height: 50).padding(.horizontal, 18)
    }
    #endif

    private var journal: some View {
        let results = book.writing ? book.entries.filter { $0.id == book.editing } : book.visible
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !book.writing { dateBar.disabled(book.editing != nil) }
                    if book.readOnly {
                        Text("日记处于只读状态，已暂停同步。").foregroundStyle(.orange).padding()
                    } else if book.feed != .trash && book.editing == nil {
                        NewRecordComposer()
                    }
                    if !book.writing && !book.entries.isEmpty {
                        feedBar(results.count).disabled(book.editing != nil)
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
                .padding(.horizontal, 36).padding(.top, book.writing ? 0 : 30)
                #else
                .padding(.horizontal, book.writing ? 12 : JournalStyle.gutter).padding(.top, book.writing ? 0 : 4)
                #endif
                .padding(.bottom, book.writing ? 0 : 44)
                .frame(maxWidth: .infinity).id("top").journalScrollContent()
            }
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
        }
    }

    private var dateBar: some View {
        let key = book.feed.day ?? book.today
        let date = CalendarDay.date(key) ?? Date()
        return HStack(alignment: .center, spacing: JournalStyle.Space.small) {
            #if os(macOS)
            if book.sidebarHidden {
                ToolButton(icon: JournalIcon.sidebar, label: "显示侧边栏") { book.sidebarHidden = false }
            }
            #endif
            VStack(alignment: .leading, spacing: 7) {
                Button { calendar = true } label: {
                    HStack(alignment: .center, spacing: JournalStyle.Space.small) {
                        Text(JournalDate.heading(date, year: key.prefix(4) != book.today.prefix(4)))
                            .font(JournalStyle.TypeStyle.date)
                            .lineLimit(1).minimumScaleFactor(0.68)
                        Image(systemName: JournalIcon.expand).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.hint)
                    }
                }.buttonStyle(.plain).help("选择日期").layoutPriority(1)
                    .popover(isPresented: $calendar, arrowEdge: .bottom) {
                        CalendarPanel { book.select(.day($0)); calendar = false }
                            .frame(width: 265).padding(18).presentationCompactAdaptation(.popover)
                    }
                HStack(spacing: 10) {
                    Text(JournalDate.weekday(date))
                    Circle().fill(Color.hint).frame(width: 3, height: 3)
                    if let origin = book.topicOrigin {
                        Button("返回\(origin.rawValue)") { book.openPage(origin) }
                            .buttonStyle(.plain).foregroundStyle(Color.leaf)
                    } else if book.feed != .all || !book.query.isEmpty || book.moodFilter != nil {
                        Button("返回全部") { book.select(.all) }.buttonStyle(.plain).foregroundStyle(Color.leaf)
                    } else {
                        templates
                    }
                }.font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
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

    private var templates: some View {
        Menu {
            Button("今天的小事", systemImage: JournalIcon.sun) { appendPrompt("今天最想留住的一刻是") }
            Button("想法卡片", systemImage: JournalIcon.idea) { appendPrompt("## 一个想法\n\n我的观察：\n\n为什么重要：\n\n还能和什么联系起来：") }
            Button("下一步行动", systemImage: JournalIcon.tasks) { appendPrompt("- [ ] ") }
            Divider()
            Button("一周回顾", systemImage: JournalIcon.review) { book.showWeek = true }
        } label: {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: JournalIcon.idea).foregroundStyle(Color.sunshine)
                Text("写作灵感")
            }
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
        HStack(spacing: JournalStyle.Space.small) {
            Text(book.query.isEmpty ? book.feed.title : "搜索结果")
                .font(JournalStyle.TypeStyle.section).foregroundStyle(Color.ink).lineLimit(1)
            Text(String(count)).font(JournalStyle.TypeStyle.count)
                .padding(.vertical, 3).padding(.horizontal, JournalStyle.Space.small)
                .foregroundStyle(Color.quiet).background(Color.panel, in: Capsule())
            Spacer(minLength: 1)
            Menu {
                Button("全部心情") { book.moodFilter = nil }
                ForEach(JournalMood.all, id: \.emoji) { item in
                    Button(item.emoji + " " + item.name) { book.moodFilter = item.emoji }
                }
            } label: {
                if let mood = book.moodFilter { Text(mood).accessibilityLabel(JournalMood.label(mood)) }
                else { Image(systemName: JournalIcon.filter).frame(width: 26, height: 30) }
            }.quietMenu().help("按心情筛选").accessibilityLabel("按心情筛选")
            Menu {
                Button("最新在前") { book.newestFirst = true }
                Button("最早在前") { book.newestFirst = false }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: book.newestFirst ? JournalIcon.down : JournalIcon.up)
                    Text(book.newestFirst ? "最新在前" : "最早在前").fixedSize()
                }.frame(minHeight: 30)
            }.quietMenu()
        }
        .font(.system(size: 13)).foregroundStyle(Color.quiet)
        .padding(.top, book.editing == nil ? 26 : 6).padding(.bottom, 13)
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
                .padding(.horizontal, JournalStyle.Space.medium).padding(.vertical, 11)
                .foregroundStyle(Color.leaf).background(Color.panel, in: Capsule())
        }.buttonStyle(.plain)
    }

    private var emptyView: some View {
        let first = book.entries.isEmpty && book.feed == .all && book.query.isEmpty && book.moodFilter == nil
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
                }.buttonStyle(.plain).padding(.top, 10)
            } else {
                Image(systemName: JournalIcon.file).font(.system(size: 33)).foregroundStyle(Color.hint)
                Text(!book.query.isEmpty || book.moodFilter != nil ? "没有匹配的记录" :
                     book.feed == .trash ? "回收站是空的" :
                     book.feed == .starred ? "还没有星标记录" :
                     book.feed == .unfiled ? "已经全部整理好了" :
                     book.feed == .tasks ? "待办都完成了" :
                     book.feed.day != nil ? "这一天还没有记录" : "没有匹配的记录")
                    .foregroundStyle(Color.quiet)
            }
        }.font(JournalStyle.TypeStyle.body).frame(maxWidth: .infinity).padding(.top, 26)
    }
}

// Isolate per-keystroke observation from the potentially large timeline.
private struct NewRecordComposer: View {
    @Environment(Notebook.self) private var book
    var body: some View {
        @Bindable var book = book
        Composer(text: Binding(get: { book.draft.text }, set: { value in
            var draft = book.draft
            if draft.text.isEmpty { draft.day = book.feed.day ?? book.today }
            draft.text = value
            if value.isEmpty { draft.day = nil }
            book.draft = draft
        }), mood: $book.draft.mood, focused: $book.focusEditor, submit: book.post)
            .disabled(book.editing != nil)
        if !book.writing, let key = book.draft.day, key != (book.feed.day ?? book.today) {
            HStack {
                Text("草稿日期 \(key)")
                Button("改为当前所选日期") { book.draft.day = book.feed.day ?? book.today }
            }.font(.footnote).foregroundStyle(Color.quiet).padding(.top, JournalStyle.Space.small)
        }
    }
}
