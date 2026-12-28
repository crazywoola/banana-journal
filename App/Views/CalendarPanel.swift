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
        CalendarMonth(month: month, browsedMonth: $browsedMonth,
                      today: book.today, selected: book.feed.day,
                      mode: popover ? .popover : .inline, recordedDays: book.days,
                      compactHeader: compactHeader, onSelect: onSelect)
    }
}

/// The journal marks days with entries. The scheduling picker shows neighboring
/// dates instead, and reports a selection without changing journal navigation.
struct CalendarMonth: View {
    enum Mode { case inline, popover, schedule }

    let month: Date
    @Binding var browsedMonth: Date?
    let today: String
    let selected: String?
    let mode: Mode
    var recordedDays: Set<String> = []
    var compactHeader = false
    var onSelect: (String) -> Void

    private var scheduling: Bool { mode == .schedule }
    private var metrics: JournalStyle.CalendarMetrics {
        switch mode {
        case .inline: .inline
        case .popover: .popover
        case .schedule: .schedule
        }
    }

    private var headingInset: CGFloat {
        switch mode {
        case .inline: JournalStyle.Space.medium
        case .popover: JournalStyle.Space.small
        case .schedule: JournalStyle.Space.tight
        }
    }

    var body: some View {
        VStack(spacing: compactHeader ? JournalStyle.Space.tight : JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.tight) {
                Text(JournalDate.month(month))
                    .font(mode == .inline ? JournalStyle.TypeStyle.action : JournalStyle.TypeStyle.section)
                    .monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if mode == .popover {
                    Button { onSelect(today) } label: {
                        Text("今天").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                            .frame(minWidth: 48, minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle(selected: true, radius: JournalStyle.tool / 2))
                    .accessibilityIdentifier("calendar.today").help("跳到今天")
                }
                calendarButton(JournalIcon.back, "上个月", -1)
                calendarButton(JournalIcon.forward, "下个月", 1)
            }
            .padding(.leading, headingInset)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
                ForEach(Array("一二三四五六日"), id: \.self) { label in
                    Text(String(label)).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                        .frame(height: compactHeader ? nil : metrics.diameter)
                        .padding(.bottom, JournalStyle.Space.tight)
                        .accessibilityHidden(true)
                }
                ForEach(Array(CalendarDay.monthGrid(containing: month, includeAdjacentDays: scheduling).enumerated()), id: \.offset) { _, date in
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
               let next = calendar.date(byAdding: .month, value: direction, to: start),
               calendar.component(.era, from: next) == 1, calendar.component(.year, from: next) <= 9999 {
                browsedMonth = next
            }
        }
        .accessibilityIdentifier(direction < 0 ? "calendar.previous" : "calendar.next")
    }

    private func dayButton(_ date: Date) -> some View {
        let key = CalendarDay.key(date)
        return CalendarDateButton(
            day: CalendarDay.calendar.component(.day, from: date), metrics: metrics,
            showMarker: !scheduling,
            adjacent: scheduling && !CalendarDay.calendar.isDate(date, equalTo: month, toGranularity: .month),
            today: key == today, selected: selected == key, recorded: recordedDays.contains(key)
        ) { onSelect(key) }
        .accessibilityIdentifier("calendar.day." + key)
        .accessibilityLabel(JournalDate.label(key, today: today))
    }
}

private struct CalendarDateButton: View {
    let day: Int
    let metrics: JournalStyle.CalendarMetrics
    let showMarker, adjacent: Bool
    let today, selected, recorded: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    private var fill: Color {
        if selected { return .pine }
        if today { return .honey }
        return hovered && enabled ? .hover : .clear
    }

    private var textColor: Color {
        if selected { return .onPine }
        if today { return .onHoney }
        if hovered && enabled { return .linkHover }
        return adjacent ? .hint : .ink
    }

    var body: some View {
        Button(action: action) {
            // The marker always owns its own space, outside the number's circle.
            VStack(spacing: JournalStyle.CalendarMetrics.markerGap) {
                Text(String(day))
                    .font(.system(size: metrics.fontSize, weight: today || selected ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                    .frame(maxWidth: metrics.diameter, minHeight: metrics.diameter)
                    .background(fill, in: Circle())
                    .overlay {
                        if selected || today {
                            Circle().strokeBorder(Color.ink.opacity(hovered && enabled ? 0.22 : 0))
                        }
                    }
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: hovered)
                    .padding(.horizontal, 2)
                if showMarker {
                    Circle().fill(recorded ? Color.leaf : .clear)
                        .frame(width: JournalStyle.CalendarMetrics.marker, height: JournalStyle.CalendarMetrics.marker)
                }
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
