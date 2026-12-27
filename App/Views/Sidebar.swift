import SwiftUI
import JournalCore

struct Sidebar: View {
    @Environment(Notebook.self) private var book
    @FocusState private var searching: Bool
    @State private var hovering: String?
    @AppStorage("calendarOpen") private var calendarOpen = false
    @AppStorage("topicsOpen") private var topicsOpen = true
    var body: some View {
        @Bindable var book = book
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: JournalStyle.Space.small) {
                Image("BananaMark").resizable().scaledToFit().frame(width: 35, height: 35)
                Text("蕉记").font(.system(size: 21, weight: .semibold, design: .serif)).tracking(2)
                Spacer()
                #if os(macOS)
                ToolButton(icon: JournalIcon.sidebar, label: "隐藏侧边栏", size: 15) { book.sidebarHidden = true }
                #else
                ToolButton(icon: JournalIcon.close, label: "关闭") { book.showSidebar = false }
                #endif
            }.padding(.horizontal, 6).padding(.bottom, JournalStyle.Space.regular)
            #if os(macOS)
            HStack(spacing: 7) {
                Image(systemName: JournalIcon.search).font(JournalStyle.TypeStyle.body)
                TextField("搜索记录", text: $book.query)
                    .textFieldStyle(.plain).font(JournalStyle.TypeStyle.body).focused($searching)
                    .onChange(of: book.showSearch, initial: true) { searching = book.showSearch }
                    .onChange(of: searching) {
                        if searching && book.activePage != .journal { book.openPage(.journal) }
                        book.showSearch = searching
                    }
                    .onExitCommand { book.query = ""; searching = false }
                if !book.query.isEmpty {
                    Button { book.query = "" } label: { Image(systemName: JournalIcon.clear) }.buttonStyle(.plain)
                } else {
                    Text("⌘F").font(JournalStyle.TypeStyle.caption)
                }
            }.foregroundStyle(Color.quiet)
                .padding(.horizontal, 11).frame(height: 37)
                .background(Color.paper.opacity(0.9), in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
                .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.row).stroke(searching ? Color.leaf : .hairline))
                .padding(.bottom, 13)
            #endif
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(JournalIcon.journal, "全部记录", selected: book.activePage == .journal && book.feed == .all, count: book.entries.lazy.filter { $0.deletedAt == nil }.count) { book.select(.all) }
                    row(JournalIcon.star, "星标记录", selected: book.activePage == .journal && book.feed == .starred) { book.select(.starred) }
                    if !book.unfiled.isEmpty || book.feed == .unfiled {
                        row(JournalIcon.unfiled, "待整理", selected: book.activePage == .journal && book.feed == .unfiled, count: book.unfiled.count) { book.select(.unfiled) }
                    }
                    if !book.tasks.isEmpty || book.feed == .tasks {
                        row(JournalIcon.tasks, "待办事项", selected: book.activePage == .journal && book.feed == .tasks, count: book.tasks.count) { book.select(.tasks) }
                    }
                    row(JournalIcon.review, "一周回顾") { book.showWeek = true }
                    separator
                    page(.discovery, icon: JournalIcon.discovery)
                    page(.graph, icon: JournalIcon.graph)
                    page(.topics, icon: JournalIcon.tag, count: book.topics.count)
                    separator
                    if !book.frequentTopics.isEmpty {
                        HStack(spacing: JournalStyle.Space.tight) {
                            Button { if calendarOpen { calendarOpen = false } else { topicsOpen.toggle() } } label: {
                                HStack(spacing: 6) {
                                    Text("常用主题").font(JournalStyle.TypeStyle.caption)
                                    if !calendarOpen {
                                        Image(systemName: topicsOpen ? JournalIcon.expand : JournalIcon.forward).font(.caption2)
                                    }
                                    Spacer()
                                }.frame(height: 30).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(calendarOpen ? Color.hint : Color.quiet)
                            ToolButton(icon: JournalIcon.calendar, label: calendarOpen ? "收起日历" : "展开日历",
                                       active: calendarOpen, size: 15) { calendarOpen.toggle() }
                        }.padding(.leading, JournalStyle.Space.medium).padding(.trailing, 5)
                        if !calendarOpen && topicsOpen {
                            ForEach(book.frequentTopics, id: \.self) { name in
                                row(book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link, name,
                                    selected: book.activePage == .journal && book.feed == .topic(name),
                                    count: book.topics[name]) { book.select(.topic(name)) }
                            }
                        }
                    }
                    if calendarOpen || book.frequentTopics.isEmpty {
                        CalendarPanel { book.select(.day($0)) }.padding(.horizontal, 6)
                    }
                }
            }.scrollIndicators(.hidden)
            row(JournalIcon.trash, "回收站", selected: book.activePage == .journal && book.feed == .trash) { book.select(.trash) }
            Divider().padding(.vertical, 10)
            HStack(spacing: 6) {
                Button { book.showSettings = true } label: {
                    HStack(spacing: JournalStyle.Space.small) {
                        Image(systemName: book.syncIssue != nil ? JournalIcon.cloudAlert :
                                book.mode == .local ? JournalIcon.local : JournalIcon.cloudSync)
                            .font(.system(size: 16)).foregroundStyle(book.syncIssue == nil ? Color.quiet : .orange)
                        Text(book.indexing ? "更新索引…" : book.syncing ? "同步中…" : book.syncIssue != nil ? "同步异常" : book.mode.rawValue)
                            .font(.system(size: 13))
                    }
                }.buttonStyle(.plain)
                Spacer()
                ToolButton(icon: JournalIcon.settings, label: "设置与导入") { book.showSettings = true }
            }.padding(.leading, 10).foregroundStyle(Color.quiet)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, JournalStyle.Space.regular).padding(.bottom, 14)
        #if os(macOS)
        .padding(.top, 42)
        #else
        .padding(.top, 20)
        #endif
        .background(Color.panel.ignoresSafeArea())
        .disabled(book.editing != nil || book.savingBatch || book.composingText)
    }

    private var separator: some View {
        Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 7).padding(.horizontal, 6)
    }

    private func page(_ page: JournalPage, icon: String, count: Int? = nil) -> some View {
        row(icon, page.rawValue, selected: book.activePage == page, count: count) { book.openPage(page) }
    }

    private func row(_ icon: String, _ name: String, selected: Bool = false,
                     count: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: JournalStyle.Space.medium) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 19)
                    .foregroundStyle(selected ? Color.leaf : Color.quiet)
                Text(name).font(.system(size: 14, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").font(.caption).foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, JournalStyle.Space.medium)
            .frame(height: JournalStyle.rowHeight)
            .foregroundStyle(selected ? Color.leaf : .ink)
            .background(selected ? Color.selection : hovering == icon + name ? Color.paper : .clear,
                        in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hovering = $0 ? icon + name : nil }
    }
}
