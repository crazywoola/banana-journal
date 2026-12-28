import SwiftUI
import JournalCore

struct TodoPage: View {
    @Environment(Notebook.self) private var book
    @State private var source: JournalReference?
    @State private var scheduling: Notebook.OpenTodo?

    var body: some View {
        let items = book.openTodos
        ScrollView {
            Group {
                if items.isEmpty {
                    empty
                } else {
                    // Regroup even when the page stays open past a deadline or midnight.
                    TimelineView(.everyMinute) { clock in
                        let today = CalendarDay.key(clock.date)
                        let time = JournalDate.clock(clock.date)
                        let groups = Dictionary(grouping: items) { TodoGroup($0.todo, today: today, time: time) }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(TodoGroup.allCases, id: \.self) { group in
                                if let rows = groups[group] {
                                    Section {
                                        // After rescheduling, a row can move between lazy sections.
                                        // Rebind its actions to the new Markdown, even at the same line.
                                        ForEach(group.ordered(rows), id: \.self) { item in
                                            TodoRow(item: item, group: group, today: today,
                                                    scheduling: $scheduling,
                                                    showSource: { source = JournalReference(item.entryID) })
                                        }
                                    } header: {
                                        group.header(count: rows.count)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: JournalStyle.readingWidth)
            .frame(maxWidth: .infinity)
            .padding(.bottom, JournalStyle.Space.large)
            .journalScrollContent()
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .accessibilityIdentifier("todo.page")
        .sheet(item: $source) { EntryReferenceReader(reference: $0) }
        #if os(iOS)
        .sheet(item: $scheduling) { TodoSchedule(item: $0) }
        #endif
    }

    private var empty: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Image(systemName: JournalIcon.tasks)
                .font(.system(size: 30, weight: .medium)).foregroundStyle(Color.leaf)
                .frame(width: 68, height: 68).background(Color.selection, in: Circle())
            Text("没有未完成的待办").font(JournalStyle.TypeStyle.section)
            Text("在日记里这样写，保存后就会出现在这里。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
            Text(verbatim: "- [ ] 给阳台的植物浇水")
                .font(.system(size: 14, design: .monospaced))
                .padding(JournalStyle.Space.medium).paperSurface()
                .textSelection(.enabled)
            Button("写记录") { book.compose() }.buttonStyle(JournalButton())
                .disabled(book.readOnly || !book.canNavigate).padding(.top, 6)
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

    private var label: (String, String) {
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
            Text(label.0).font(JournalStyle.TypeStyle.section).foregroundStyle(Color.ink)
            JournalCount(value: count)
        }
        .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.small)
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

    private var scheduleLabel: String {
        guard let day = item.todo.day else { return "安排日期" }
        let date: String
        if day == today { date = "今天" }
        else if let value = CalendarDay.date(day), CalendarDay.calendar.isDateInTomorrow(value) {
            date = "明天"
        } else if day.prefix(4) == today.prefix(4), let value = CalendarDay.date(day) {
            date = JournalDate.heading(value)
        } else { date = day.replacingOccurrences(of: "-", with: ".") }
        return date + (item.todo.time.map { "  " + $0 } ?? "")
    }

    private var sourceButton: some View {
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
        .accessibilityLabel("查看 \(item.entryDay) 的原文，\(item.displayTitle)")
        .accessibilityIdentifier("todo.source")
    }

    var body: some View {
        let disabled = book.readOnly || !book.canNavigate || book.syncing
        HStack(alignment: .top, spacing: JournalStyle.Space.tight) {
            Button { book.completeTodo(item) } label: {
                Image(systemName: JournalIcon.option)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.leaf)
                    .frame(width: JournalStyle.rowHeight, height: JournalStyle.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(JournalActionStyle(radius: JournalStyle.rowHeight / 2)).disabled(disabled)
            .accessibilityLabel("标为完成，\(item.displayTitle)").help("标为完成")
            .accessibilityIdentifier("todo.complete")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: item.displayTitle)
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
                sourceButton
                #else
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: JournalStyle.Space.tight) {
                        sourceButton.fixedSize()
                        Spacer(minLength: 0)
                        scheduleButton.fixedSize().disabled(disabled)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        sourceButton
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
                .padding(.top, JournalStyle.Space.small)
            #endif
        }
        .padding(.vertical, JournalStyle.Space.small)
        .padding(.trailing, JournalStyle.Space.small)
        .overlay(alignment: .bottom) {
            Color.hairline.frame(height: 1)
                .padding(.leading, JournalStyle.rowHeight + 2 * JournalStyle.Space.tight)
        }
    }

    private var scheduleButton: some View {
        let fill = group == .overdue ? Color.cautionPanel : group == .today ? .selection : Color.panel
        let radius = JournalStyle.Radius.row
        return Button { scheduling = item } label: {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: item.todo.day == nil ? JournalIcon.schedule : JournalIcon.calendar)
                    .environment(\.locale, Locale(identifier: "en_US"))
                Text(verbatim: scheduleLabel).monospacedDigit().lineLimit(1)
            }
            .font(JournalStyle.TypeStyle.label)
            .padding(.horizontal, JournalStyle.Space.medium)
            .foregroundStyle(group.color)
            .frame(minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle(radius: radius, hover: group == .overdue ? .caution.opacity(0.08) : .hover,
                                        pressed: group == .overdue ? .caution.opacity(0.15) : .pressed))
        .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .help("设置日期和时间")
        .accessibilityLabel(item.todo.day == nil ? "安排日期" : "修改日期和时间")
        .accessibilityValue(scheduleLabel)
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
    @State private var time: Date

    init(item: Notebook.OpenTodo) {
        self.item = item
        let now = Date()
        _date = State(initialValue: item.todo.day.flatMap(CalendarDay.date) ?? now)
        _hasTime = State(initialValue: item.todo.time != nil)
        // Time is a local wall-clock value independent of the chosen date.
        let parts = item.todo.time?.split(separator: ":").compactMap { Int($0) } ?? []
        let nextHour = CalendarDay.calendar.component(.hour, from: now) + 1
        let isToday = item.todo.day == nil || item.todo.day == CalendarDay.key(now)
        let hour = parts.count == 2 ? parts[0] : (isToday ? min(23, max(9, nextHour)) : 9)
        let minute = parts.count == 2 ? parts[1] : (isToday && nextHour == 24 ? 59 : 0)
        _time = State(initialValue: CalendarDay.calendar.date(bySettingHour: hour, minute: minute, second: 0,
                                                              of: Date(timeIntervalSinceReferenceDate: 0)) ?? now)
    }

    var body: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.small) {
                Text(verbatim: item.displayTitle)
                    .font(JournalStyle.TypeStyle.section)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(item.displayTitle).accessibilityAddTraits(.isHeader)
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
            if hasTime {
                DatePicker("时间", selection: $time, displayedComponents: .hourAndMinute)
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
                    dismiss()
                    book.scheduleTodo(item, day: nil, time: nil)
                } label: {
                    Text("清除安排").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(minHeight: JournalStyle.actionHeight)
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityIdentifier("todo.clear")
            }
            Button {
                dismiss()
                book.scheduleTodo(item, day: CalendarDay.key(date), time: hasTime ? JournalDate.clock(time) : nil)
            } label: {
                let year = !CalendarDay.calendar.isDate(date, equalTo: today, toGranularity: .year)
                Text("安排在" + JournalDate.heading(date, year: year) + " · " + JournalDate.weekday(date))
                    .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
            }
            .buttonStyle(JournalButton()).keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("todo.save")
        }
        .disabled(book.readOnly || !book.canNavigate || book.syncing)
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
        return Button { select(target(from: Date())) } label: {
            Text(verbatim: title).font(JournalStyle.TypeStyle.label)
                .foregroundStyle(selected ? Color.leaf : .quiet)
                .frame(maxWidth: .infinity, minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle(selected: selected)).accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(JournalDate.label(CalendarDay.key(value), today: CalendarDay.key(today)))
    }
}
