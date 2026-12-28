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
                        LazyVStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            ForEach(TodoGroup.allCases, id: \.self) { group in
                                if let rows = groups[group] {
                                    Section {
                                        // After rescheduling, a row can move between lazy sections.
                                        // Rebind its actions to the new Markdown, even at the same line.
                                        ForEach(group.ordered(rows), id: \.self) { item in
                                            TodoRow(item: item, group: group, today: today,
                                                    showSource: { source = JournalReference(item.entryID) },
                                                    schedule: { scheduling = item })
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
        .sheet(item: $scheduling) { TodoSchedule(item: $0) }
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
            Image(systemName: label.1).foregroundStyle(color).frame(width: 20)
            Text(label.0).font(JournalStyle.TypeStyle.section)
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
    let showSource: () -> Void
    let schedule: () -> Void

    private var scheduleLabel: String {
        guard let day = item.todo.day else { return "安排日期" }
        let date: String
        if day == today { date = "今天" }
        else if day.prefix(4) == today.prefix(4), let value = CalendarDay.date(day) {
            date = JournalDate.heading(value)
        } else { date = day.replacingOccurrences(of: "-", with: ".") }
        return date + (item.todo.time.map { "  " + $0 } ?? "")
    }

    private func sourceLabel(_ text: String) -> some View {
        HStack(spacing: JournalStyle.Space.tight) {
            Image(systemName: JournalIcon.journal)
            Text(verbatim: text).monospacedDigit()
            Image(systemName: JournalIcon.viewRecords).font(JournalStyle.menuChevron)
        }.fixedSize()
    }

    var body: some View {
        let title = item.todo.text.isEmpty ? "未命名待办" : String(MarkdownInline.render(item.todo.text).characters)
        let disabled = book.readOnly || !book.canNavigate || book.syncing
        HStack(alignment: .top, spacing: JournalStyle.Space.tight) {
            Button { book.completeTodo(item) } label: {
                Image(systemName: JournalIcon.unchecked).font(.system(size: 19))
                    .foregroundStyle(Color.leaf)
                    .frame(width: JournalStyle.rowHeight, height: JournalStyle.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).journalHover().disabled(disabled)
            .accessibilityLabel("标为完成，\(title)").help("标为完成")
            .accessibilityIdentifier("todo.complete")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).lineSpacing(4)
                    #if os(macOS)
                    .font(.system(size: 15))
                    #else
                    .font(.body)
                    #endif
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, JournalStyle.Space.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: JournalStyle.Space.tight) {
                    Button(action: showSource) {
                        ViewThatFits(in: .horizontal) {
                            sourceLabel(item.entryDay)
                            sourceLabel("原文")
                            Image(systemName: JournalIcon.journal).frame(minWidth: 32)
                        }
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.hint)
                        .frame(minHeight: JournalStyle.actionHeight).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).journalHover().help("查看原文")
                    .accessibilityLabel("查看 \(item.entryDay) 的原文，\(title)")
                    .accessibilityIdentifier("todo.source")
                    Spacer(minLength: 0)
                    scheduleButton.disabled(disabled).layoutPriority(1)
                }
            }
        }
        .padding(.leading, JournalStyle.Space.tight).padding(.trailing, JournalStyle.Space.medium)
        .padding(.vertical, JournalStyle.Space.tight)
        .paperSurface(radius: JournalStyle.Radius.button)
    }

    private var scheduleButton: some View {
        Button(action: schedule) {
            HStack(spacing: JournalStyle.Space.tight) {
                Image(systemName: item.todo.day == nil ? "calendar.badge.plus" : JournalIcon.calendar)
                Text(verbatim: scheduleLabel).monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
            }
            .font(JournalStyle.TypeStyle.caption).foregroundStyle(group.color)
            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: 28)
            .background(group == .overdue ? Color.cautionPanel : group == .today ? .selection : .panel,
                        in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
            .frame(minHeight: JournalStyle.actionHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain).journalHover().help("设置日期和时间")
        .accessibilityLabel(item.todo.day == nil ? "安排日期" : "修改日期和时间")
        .accessibilityValue(scheduleLabel)
        .accessibilityIdentifier("todo.schedule")
    }
}

private struct TodoSchedule: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let item: Notebook.OpenTodo
    @State private var date: Date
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
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            JournalSheetHeader(title: "安排待办") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                    Text(verbatim: String(MarkdownInline.render(item.todo.text).characters))
                        .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineLimit(2)
                    HStack {
                        Label("日期", systemImage: JournalIcon.calendar)
                        Spacer()
                        DatePicker("日期", selection: $date, displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.compact).accessibilityIdentifier("todo.date")
                    }
                    HStack(spacing: JournalStyle.Space.small) {
                        shortcut("今天", offset: 0, id: "todo.today")
                        shortcut("明天", offset: 1, id: "todo.tomorrow")
                    }
                    Divider()
                    HStack {
                        Toggle("指定时间", isOn: $hasTime)
                            .toggleStyle(.switch).accessibilityIdentifier("todo.has-time")
                        Spacer(minLength: 0)
                        if hasTime {
                            DatePicker("时间", selection: $time, displayedComponents: .hourAndMinute)
                                .datePickerStyle(.compact).labelsHidden().accessibilityIdentifier("todo.time")
                        }
                    }
                    .frame(minHeight: JournalStyle.rowHeight)
                }
                .font(JournalStyle.TypeStyle.label)
                .journalScrollContent()
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                if item.todo.day != nil {
                    Button("清除安排") {
                        book.scheduleTodo(item, day: nil, time: nil)
                        dismiss()
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.quiet)
                    .accessibilityIdentifier("todo.clear")
                }
                Spacer()
                Button("保存") {
                    book.scheduleTodo(item, day: CalendarDay.key(date), time: hasTime ? JournalDate.clock(time) : nil)
                    dismiss()
                }
                .buttonStyle(JournalButton()).keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("todo.save")
            }
            .disabled(book.readOnly || !book.canNavigate || book.syncing)
        }
        .environment(\.calendar, CalendarDay.calendar)
        .foregroundStyle(Color.ink).padding(20).sheetSize(388, 322)
        .presentationDetents([.height(370), .large])
        .accessibilityElement(children: .contain).accessibilityIdentifier("todo.editor")
    }

    private func shortcut(_ title: String, offset: Int, id: String) -> some View {
        let value = CalendarDay.calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let selected = CalendarDay.calendar.isDate(date, inSameDayAs: value)
        return Button { date = value } label: {
            Text(verbatim: title).foregroundStyle(selected ? Color.leaf : .quiet)
                .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: JournalStyle.tool)
                .background(selected ? Color.selection : .paper, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
