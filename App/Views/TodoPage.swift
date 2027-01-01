import SwiftUI
import JournalCore

struct TodoPage: View {
    @Environment(Notebook.self) private var book
    @State private var source: JournalReference?
    @State private var scheduling: Notebook.OpenTodo?
    @State private var query = ""
    @State private var scope: TodoGroup?
    @FocusState private var searching: Bool

    var body: some View {
        let items = book.openTodos
        Group {
            if items.isEmpty {
                ScrollView {
                    empty.frame(maxWidth: .infinity).journalScrollContent()
                }
            } else {
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                // Search the source text without rendering Markdown for offscreen tasks.
                let matches = term.isEmpty ? items : items.filter {
                    $0.todo.text.localizedStandardContains(term) || $0.entryDay.contains(term)
                        || $0.todo.day?.contains(term) == true || $0.todo.time?.contains(term) == true
                }
                // Regroup even when the page stays open past a deadline or midnight.
                TimelineView(.everyMinute) { clock in
                    board(matches, now: clock.date)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("todo.page")
        .sheet(item: $source) { EntryReferenceReader(reference: $0) }
        #if os(iOS)
        .sheet(item: $scheduling) { TodoSchedule(item: $0) }
        #endif
    }

    private func board(_ matches: [Notebook.OpenTodo], now: Date) -> some View {
        let today = CalendarDay.key(now)
        let time = JournalDate.clock(now)
        let groups = Dictionary(grouping: matches) { TodoGroup($0.todo, today: today, time: time) }
        let visible = TodoGroup.allCases.filter { (scope == nil || scope == $0) && groups[$0] != nil }
        return VStack(spacing: JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.small) {
                JournalSearchField(title: "搜索待办", text: $query, focused: $searching, identifier: "todo.search")
                    .frame(minWidth: 136)
                filters(groups, total: matches.count).layoutPriority(1)
            }
            .frame(maxWidth: JournalStyle.readingWidth)

            ScrollView {
                Group {
                    if visible.isEmpty {
                        noResults(count: matches.count)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(visible, id: \.self) { group in
                                section(group, rows: group.ordered(groups[group] ?? []), today: today)
                            }
                        }
                    }
                }
                .frame(maxWidth: JournalStyle.readingWidth)
                .frame(maxWidth: .infinity)
                .padding(.bottom, JournalStyle.Space.large)
                .journalScrollContent()
            }
            .scrollDismissesKeyboard(.interactively)
            .id(scope).id(query)
        }
    }

    private func section(_ group: TodoGroup, rows: [Notebook.OpenTodo], today: String) -> some View {
        Section {
            // Rebind actions to the new Markdown after a date or line change.
            ForEach(rows, id: \.self) { item in
                TodoRow(item: item, group: group, today: today, scheduling: $scheduling,
                        showSource: { source = JournalReference(item.entryID) })
                    .overlay(alignment: .bottom) {
                        if item.id != rows.last?.id {
                            Color.hairline.frame(height: 1)
                                .padding(.leading, JournalStyle.rowHeight + JournalStyle.Space.small)
                        }
                    }
            }
        } header: {
            if scope == nil { group.header(count: rows.count) }
        }
    }

    private func noResults(count: Int) -> some View {
        JournalPageEmpty(title: count == 0 ? "没有匹配的待办" : "这个分组没有待办",
                         detail: count == 0 ? "换个关键词，或输入日记日期、安排日期或时间。" : "其他分组还有 \(count) 条待办。",
                         icon: count == 0 ? JournalIcon.search : JournalIcon.tasks,
                         actionTitle: "显示全部") {
            query = ""
            scope = nil
            searching = false
        }
    }

    private func filters(_ groups: [TodoGroup: [Notebook.OpenTodo]], total: Int) -> some View {
        let choices: [TodoGroup?] = [nil] + TodoGroup.allCases
        func count(_ group: TodoGroup?) -> Int {
            group.map { groups[$0]?.count ?? 0 } ?? total
        }
        func title(_ group: TodoGroup?) -> String { group?.label.0 ?? "全部" }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: JournalStyle.Space.tight) {
                ForEach(choices, id: \.self) { group in
                    let selected = scope == group
                    Button { scope = group } label: {
                        HStack(spacing: JournalStyle.Space.tight) {
                            Text(verbatim: title(group)).font(JournalStyle.TypeStyle.label)
                            Text(String(count(group))).font(JournalStyle.TypeStyle.count).monospacedDigit()
                                .foregroundStyle(selected ? Color.leaf : .hint)
                        }
                        .foregroundStyle(selected ? Color.leaf : .quiet)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(minHeight: JournalStyle.actionHeight)
                    }
                    .buttonStyle(JournalActionStyle(selected: selected))
                    .accessibilityLabel("\(title(group))，\(count(group)) 条待办")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("todo.filter." + (group?.rawValue ?? "all"))
                }
            }.fixedSize()
            Menu {
                Picker("按日期筛选", selection: $scope) {
                    ForEach(choices, id: \.self) { group in
                        Text("\(title(group))  \(count(group))").tag(group)
                    }
                }.pickerStyle(.inline)
            } label: {
                JournalMenuLabel(title: "\(title(scope))  \(count(scope))", icon: JournalIcon.filter, active: scope != nil)
                    .monospacedDigit().frame(minHeight: JournalStyle.actionHeight)
            }
            .quietMenu().fixedSize()
            .accessibilityLabel("按日期筛选，\(title(scope))，\(count(scope)) 条")
            .accessibilityIdentifier("todo.filter")
        }
    }

    private var empty: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Image(systemName: JournalIcon.tasks)
                .accessibilityHidden(true)
                .font(.system(size: 22, weight: .medium)).foregroundStyle(Color.leaf)
                .frame(width: 52, height: 52).background(Color.selection, in: Circle())
            Text("暂无待办").font(JournalStyle.TypeStyle.section).accessibilityAddTraits(.isHeader)
            Text("在日记里这样写，保存后就能在这里安排日期。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
            Text(verbatim: "- [ ] 给阳台的植物浇水")
                .font(.system(size: 14, design: .monospaced))
                .padding(JournalStyle.Space.medium).paperSurface()
                .textSelection(.enabled)
            Button("写记录") { book.compose() }.buttonStyle(JournalButton())
                .disabled(book.readOnly || !book.canNavigate).padding(.top, JournalStyle.Space.tight)
                .accessibilityIdentifier("todo.compose")
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, JournalStyle.Space.section)
        .accessibilityElement(children: .contain).accessibilityIdentifier("todo.empty")
    }
}

private enum TodoGroup: String, CaseIterable {
    case overdue, today, upcoming, unscheduled

    init(_ todo: JournalTodo, today: String, time: String) {
        guard let day = todo.day else { self = .unscheduled; return }
        if day == today {
            self = todo.time.map { $0 < time } == true ? .overdue : .today
        } else {
            self = day < today ? .overdue : .upcoming
        }
    }

    func ordered(_ items: [Notebook.OpenTodo]) -> [Notebook.OpenTodo] {
        guard self != .unscheduled else { return items }
        // Stable ties keep journal order. On a given day timed tasks come first.
        return items.sorted {
            let lhs = $0.todo, rhs = $1.todo
            return (lhs.day ?? "", lhs.time ?? "24:00") < (rhs.day ?? "", rhs.time ?? "24:00")
        }
    }

    var label: (String, String) {
        switch self {
        case .overdue: ("已逾期", JournalIcon.warning)
        case .today: ("今天", JournalIcon.sun)
        case .upcoming: ("接下来", JournalIcon.calendar)
        case .unscheduled: ("未安排", JournalIcon.unfiled)
        }
    }

    var color: Color {
        switch self {
        case .overdue: .caution
        case .today: .leaf
        case .upcoming, .unscheduled: .quiet
        }
    }

    func header(count: Int) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Image(systemName: label.1)
                .environment(\.locale, Locale(identifier: "en_US"))
                .foregroundStyle(color).frame(width: JournalStyle.rowHeight)
            Text(label.0).font(JournalStyle.TypeStyle.action).foregroundStyle(color)
            JournalCount(value: count)
        }
        .padding(.top, JournalStyle.Space.medium).padding(.bottom, JournalStyle.Space.tight)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("todo.group." + rawValue)
    }
}

private struct TodoRow: View {
    @Environment(Notebook.self) private var book
    let item: Notebook.OpenTodo
    let group: TodoGroup
    let today: String
    @Binding var scheduling: Notebook.OpenTodo?
    let showSource: () -> Void
    @State private var hovering = false

    private var scheduleLabel: String {
        guard let day = item.todo.day else { return "安排日期" }
        let date: String
        if day == today { date = "今天" }
        else if let value = CalendarDay.date(day) {
            if CalendarDay.calendar.isDateInTomorrow(value) { date = "明天" }
            else if CalendarDay.calendar.isDateInYesterday(value) { date = "昨天" }
            else if day.prefix(4) == today.prefix(4) { date = JournalDate.heading(value) }
            else { date = day.replacingOccurrences(of: "-", with: ".") }
        } else { date = day }
        return date + (item.todo.time.map { "  " + $0 } ?? "")
    }

    private func sourceButton(_ title: String) -> some View {
        Button(action: showSource) {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: JournalIcon.journal)
                Text(verbatim: item.entryDay).monospacedDigit().lineLimit(1)
                Image(systemName: JournalIcon.viewRecords).font(JournalStyle.menuChevron)
            }
            .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
            .padding(.horizontal, JournalStyle.Space.tight)
            #if os(macOS)
            .frame(minHeight: 24)
            #else
            .frame(minHeight: JournalStyle.actionHeight)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(JournalActionStyle()).help("查看原文")
        .accessibilityLabel("查看 \(item.entryDay) 的原文，\(title)")
        .accessibilityIdentifier("todo.source")
    }

    var body: some View {
        let title = item.displayTitle
        let disabled = book.readOnly || !book.canNavigate || book.syncing
        HStack(alignment: .top, spacing: JournalStyle.Space.tight) {
            Button {
                let revision = book.libraryRevision
                book.completeTodo(item)
                if book.libraryRevision != revision { book.message = "已标为完成" }
            } label: {
                Image(systemName: hovering && !disabled ? JournalIcon.circleCheck : JournalIcon.option)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.leaf)
                    .frame(width: JournalStyle.rowHeight, height: JournalStyle.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(JournalActionStyle(radius: JournalStyle.rowHeight / 2)).disabled(disabled)
            .onHover { hovering = $0 }
            .accessibilityLabel("标为完成，\(title)").help("标为完成")
            .accessibilityIdentifier("todo.complete")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title)
                    .lineSpacing(JournalStyle.Space.tight)
                    #if os(macOS)
                    .font(.system(size: 15, weight: .medium))
                    #else
                    .font(.body)
                    #endif
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .padding(.top, JournalStyle.Space.small)
                    #else
                    .padding(.top, JournalStyle.Space.medium)
                    #endif
                    .padding(.horizontal, JournalStyle.Space.tight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #if os(macOS)
                sourceButton(title)
                #else
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: JournalStyle.Space.tight) {
                        sourceButton(title).fixedSize()
                        Spacer(minLength: 0)
                        scheduleButton.fixedSize().disabled(disabled)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        sourceButton(title)
                        scheduleButton.disabled(disabled)
                    }
                }
                #endif
            }
            #if os(macOS)
            scheduleButton.fixedSize()
                .disabled(disabled)
                .popover(isPresented: Binding(
                    get: { scheduling == item },
                    set: { if !$0 && scheduling == item { scheduling = nil } }
                ), arrowEdge: .trailing) {
                    TodoSchedule(item: item)
                }
                .padding(.top, JournalStyle.Space.medium)
            #endif
        }
        .padding(.vertical, JournalStyle.Space.tight)
        .padding(.trailing, JournalStyle.Space.small)
    }

    private var scheduleButton: some View {
        let fill = group == .overdue ? Color.cautionPanel : group == .today ? .selection : Color.panel
        let radius = JournalStyle.Radius.row
        let icon = item.todo.time == nil ? JournalIcon.calendar : JournalIcon.clock
        let label = scheduleLabel
        return Button { scheduling = item } label: {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: item.todo.day == nil ? JournalIcon.schedule : icon)
                    .environment(\.locale, Locale(identifier: "en_US"))
                Text(verbatim: label).monospacedDigit().lineLimit(1)
            }
            .font(JournalStyle.TypeStyle.label)
            .padding(.horizontal, JournalStyle.Space.medium)
            .foregroundStyle(group.color)
            #if os(macOS)
            .frame(minHeight: JournalStyle.tool)
            #else
            .frame(minHeight: JournalStyle.actionHeight)
            #endif
        }
        .buttonStyle(JournalActionStyle(radius: radius, hover: group == .overdue ? .caution.opacity(0.08) : .hover,
                                        pressed: group == .overdue ? .caution.opacity(0.15) : .pressed))
        .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .help(item.todo.day.map { JournalDate.label($0, today: today) } ?? "设置日期和时间")
        .accessibilityLabel(item.todo.day == nil ? "安排日期" : "修改日期和时间")
        .accessibilityValue(label)
        .accessibilityIdentifier("todo.schedule")
    }
}

private extension Notebook.OpenTodo {
    var displayTitle: String {
        todo.text.isEmpty ? "未命名待办" : String(MarkdownInline.render(todo.text).characters)
    }
}

struct TodoSchedule: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let item: Notebook.OpenTodo
    @State private var date: Date
    @State private var today = Date()
    @State private var browsedMonth: Date?
    @State private var hasTime: Bool
    @State private var time: Date?

    init(item: Notebook.OpenTodo) {
        self.item = item
        let now = Date()
        _date = State(initialValue: item.todo.day.flatMap(CalendarDay.date) ?? now)
        _hasTime = State(initialValue: item.todo.time != nil)
        if let value = item.todo.time {
            let parts = value.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 { _time = State(initialValue: Self.wallTime(hour: parts[0], minute: parts[1])) }
        }
    }

    // Keep the chosen clock time independent of changes to the selected day.
    private static func wallTime(hour: Int, minute: Int) -> Date {
        CalendarDay.calendar.date(bySettingHour: hour, minute: minute, second: 0,
                                  of: Date(timeIntervalSinceReferenceDate: 0)) ?? Date()
    }

    private func suggestedTime() -> Date {
        let now = Date()
        let nextHour = CalendarDay.calendar.isDate(date, inSameDayAs: now)
            ? CalendarDay.calendar.component(.hour, from: now) + 1 : 9
        return Self.wallTime(hour: min(23, max(9, nextHour)), minute: nextHour == 24 ? 59 : 0)
    }

    var body: some View {
        let title = item.displayTitle
        VStack(spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.small) {
                Text(verbatim: title)
                    .font(JournalStyle.TypeStyle.section)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(title).accessibilityAddTraits(.isHeader)
                ToolButton(icon: JournalIcon.close, label: "取消", size: 14) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("todo.cancel")
            }
            #if os(macOS)
            dateControls
            #else
            ViewThatFits(in: .vertical) {
                dateControls.fixedSize(horizontal: false, vertical: true)
                ScrollView { dateControls }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
            }
            #endif
            timeControls
            actions
        }
        .environment(\.calendar, CalendarDay.calendar)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = Date()
        }
        .foregroundStyle(Color.ink).tint(Color.leaf)
        #if os(macOS)
        .frame(width: JournalStyle.Schedule.contentWidth)
        .journalPopover()
        .fixedSize(horizontal: true, vertical: true)
        #else
        .padding(.horizontal, JournalStyle.Space.regular)
        .padding(.top, JournalStyle.Space.large).padding(.bottom, JournalStyle.Space.small)
        .frame(maxWidth: JournalStyle.panelWidth, maxHeight: .infinity, alignment: .top)
        .presentationBackground(Color.canvas)
        .presentationDetents([.height(JournalStyle.Schedule.sheetHeight), .large])
        .presentationDragIndicator(.visible)
        #endif
        .accessibilityElement(children: .contain).accessibilityIdentifier("todo.editor")
    }

    private var dateControls: some View {
        VStack(spacing: JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.tight) {
                shortcut("今天", offset: 0, id: "todo.today")
                shortcut("明天", offset: 1, id: "todo.tomorrow")
                shortcut("一周后", offset: 7, id: "todo.week")
            }
            .padding(JournalStyle.Space.tight)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
            CalendarMonth(month: browsedMonth ?? date, browsedMonth: $browsedMonth,
                          today: CalendarDay.key(today), selected: CalendarDay.key(date),
                          mode: .schedule, compactHeader: true) { key in
                if let value = CalendarDay.date(key) { select(value) }
            }
        }
    }

    private var timeControls: some View {
        HStack(spacing: JournalStyle.Space.small) {
            Label("指定时间", systemImage: JournalIcon.clock)
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.quiet)
                .fixedSize()
            Spacer(minLength: 0)
            if hasTime, let value = Binding($time) {
                DatePicker("时间", selection: value, displayedComponents: .hourAndMinute)
                    #if os(macOS)
                    .datePickerStyle(.field)
                    #else
                    .datePickerStyle(.compact)
                    #endif
                    .labelsHidden().accessibilityIdentifier("todo.time")
            }
            Toggle("指定时间", isOn: $hasTime)
                .labelsHidden().toggleStyle(.switch)
                #if os(macOS)
                .controlSize(.small)
                #endif
                .onChange(of: hasTime) {
                    if hasTime && time == nil { time = suggestedTime() }
                }
                .accessibilityIdentifier("todo.has-time")
        }
        .frame(minHeight: JournalStyle.rowHeight)
        .padding(.horizontal, JournalStyle.Space.tight)
        .padding(.top, JournalStyle.Space.small)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
    }

    private var actions: some View {
        HStack(spacing: JournalStyle.Space.small) {
            if item.todo.day != nil {
                Button {
                    save(clear: true)
                } label: {
                    Text("清除安排").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(minHeight: JournalStyle.actionHeight)
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityIdentifier("todo.clear")
            }
            Button {
                save(clear: false)
            } label: {
                Text("安排在" + destination).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
            }
            .buttonStyle(JournalButton()).keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("todo.save")
        }
        .disabled(book.readOnly || !book.canNavigate || book.syncing)
    }

    private var destination: String {
        let year = !CalendarDay.calendar.isDate(date, equalTo: today, toGranularity: .year)
        let day = JournalDate.heading(date, year: year)
        if hasTime, let time { return day + "  " + JournalDate.clock(time) }
        return day + " · " + JournalDate.weekday(date)
    }

    private func save(clear: Bool) {
        let revision = book.libraryRevision
        dismiss()
        book.scheduleTodo(item, day: clear ? nil : CalendarDay.key(date),
                          time: !clear && hasTime ? time.map(JournalDate.clock) : nil)
        if book.libraryRevision != revision {
            book.message = clear ? "已清除安排" : "已安排在" + destination
        }
    }

    private func select(_ value: Date) {
        date = value
        browsedMonth = nil
    }

    private func shortcut(_ title: String, offset: Int, id: String) -> some View {
        func target(from day: Date) -> Date {
            CalendarDay.calendar.date(byAdding: .day, value: offset, to: day) ?? day
        }
        let value = target(from: today)
        let selected = CalendarDay.calendar.isDate(date, inSameDayAs: value)
        let parts = CalendarDay.calendar.dateComponents([.month, .day], from: value)
        return Button { select(target(from: Date())) } label: {
            VStack(spacing: 2) {
                Text(verbatim: title).font(JournalStyle.TypeStyle.label)
                Text(verbatim: "\(parts.month!)/\(parts.day!)  周\(JournalDate.weekday(value).suffix(1))")
                    .font(JournalStyle.TypeStyle.caption).monospacedDigit()
                    .foregroundStyle(selected ? Color.leaf : .quiet)
            }
            .foregroundStyle(selected ? Color.leaf : .ink)
            .frame(maxWidth: .infinity, minHeight: JournalStyle.Schedule.shortcutHeight)
        }
        .buttonStyle(JournalActionStyle(selected: selected)).accessibilityIdentifier(id)
        .accessibilityLabel(title).accessibilityValue(JournalDate.heading(value) + JournalDate.weekday(value))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(JournalDate.label(CalendarDay.key(value), today: CalendarDay.key(today)))
    }
}
