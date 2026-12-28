import SwiftUI
import JournalCore

/// Present outside the scrollable document so changing months never moves the source button.
struct JournalCalendarPopover: View {
    @Environment(Notebook.self) private var book
    @Binding var isPresented: Bool

    var body: some View {
        CalendarPanel(popover: true) { day in
            isPresented = false
            book.select(.day(day))
        }
        .frame(idealWidth: JournalStyle.CalendarMetrics.popoverWidth,
               maxWidth: JournalStyle.CalendarMetrics.popoverWidth)
        .journalPopover(compactHeight: .sheet)
    }
}

struct CalendarPanel: View {
    @Environment(Notebook.self) private var book
    @State private var browsedMonth: Date?
    var popover = false
    var onSelect: (String) -> Void

    // AppKit sizes a popover before onAppear. Use the selected month on the
    // first layout pass, including when its last day falls in the sixth row.
    private var month: Date { browsedMonth ?? book.feed.day.flatMap(CalendarDay.date) ?? Date() }

    private typealias Metrics = JournalStyle.CalendarMetrics
    private var metrics: Metrics { popover ? .popover : .inline }

    var body: some View {
        Group {
            if popover {
                #if os(macOS)
                calendar().fixedSize(horizontal: false, vertical: true)
                #else
                // Keep the displayed month above the layout choice. Moving between
                // five and six weeks must not reset it when the panel changes height.
                ViewThatFits(in: .vertical) {
                    calendar().fixedSize(horizontal: false, vertical: true)
                    // Trim header whitespace before resorting to scrolling.
                    // Every date keeps its full hit target, even in landscape.
                    calendar(compactHeader: true).fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        calendar(compactHeader: true)
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize)
                }
                #endif
            } else {
                calendar()
            }
        }
        .foregroundStyle(Color.ink)
        .onChange(of: book.feed) { browsedMonth = nil }
    }

    private func calendar(compactHeader: Bool = false) -> some View {
        VStack(spacing: compactHeader ? JournalStyle.Space.tight : JournalStyle.Space.small) {
            HStack(spacing: 3) {
                Text(JournalDate.month(month))
                    .font(popover ? JournalStyle.TypeStyle.section : JournalStyle.TypeStyle.action)
                    .monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if popover {
                    Button { onSelect(book.today) } label: {
                        Text("今天").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                            .frame(minWidth: 48, minHeight: JournalStyle.tool)
                            .background(Color.selection, in: Capsule()).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("calendar.today").help("跳到今天")
                }
                calendarButton(JournalIcon.back, "上个月", -1)
                calendarButton(JournalIcon.forward, "下个月", 1)
            }
            .padding(.leading, popover ? JournalStyle.Space.small : JournalStyle.Space.medium)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
                ForEach(Array("一二三四五六日"), id: \.self) { label in
                    Text(String(label)).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                        .frame(height: compactHeader ? nil : metrics.diameter)
                        .padding(.bottom, JournalStyle.Space.tight)
                        .accessibilityHidden(true)
                }
                ForEach(Array(CalendarDay.monthGrid(containing: month).enumerated()), id: \.offset) { _, date in
                    if let date { dayButton(date) }
                    else { Color.clear.frame(height: metrics.rowHeight) }
                }
            }
        }
    }

    private func calendarButton(_ icon: String, _ label: String, _ direction: Int) -> some View {
        ToolButton(icon: icon, label: label, size: 13) {
            let calendar = CalendarDay.calendar
            if let start = calendar.dateInterval(of: .month, for: month)?.start,
               let next = calendar.date(byAdding: .month, value: direction, to: start) { browsedMonth = next }
        }
        .accessibilityIdentifier(direction < 0 ? "calendar.previous" : "calendar.next")
    }

    private func dayButton(_ date: Date) -> some View {
        let key = CalendarDay.key(date)
        return CalendarDateButton(
            day: CalendarDay.calendar.component(.day, from: date), metrics: metrics,
            today: key == book.today, selected: book.feed.day == key, recorded: book.days.contains(key)
        ) { onSelect(key) }
        .accessibilityIdentifier("calendar.day." + key)
        .accessibilityLabel(JournalDate.label(key, today: book.today))
    }
}

private struct CalendarDateButton: View {
    let day: Int
    let metrics: JournalStyle.CalendarMetrics
    let today, selected, recorded: Bool
    let action: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return .pine }
        if today { return .honey }
        return hovered ? .selection : .clear
    }

    var body: some View {
        Button(action: action) {
            // The marker always owns its own space, outside the number's circle.
            VStack(spacing: JournalStyle.CalendarMetrics.markerGap) {
                Text(String(day))
                    .font(.system(size: metrics.fontSize, weight: today || selected ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.onPine : today ? Color.onHoney : .ink)
                    .frame(maxWidth: metrics.diameter, minHeight: metrics.diameter)
                    .background(fill, in: Circle())
                    .padding(.horizontal, 2)
                Circle().fill(recorded ? Color.leaf : .clear)
                    .frame(width: JournalStyle.CalendarMetrics.marker, height: JournalStyle.CalendarMetrics.marker)
            }
            .frame(maxWidth: .infinity, minHeight: metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(recorded ? "有记录" : "")
    }
}
