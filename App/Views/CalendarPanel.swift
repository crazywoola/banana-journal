import SwiftUI
import JournalCore

struct CalendarPanel: View {
    @Environment(Notebook.self) private var book
    @State private var month = Date()
    var popover = false
    var onSelect: (String) -> Void

    private var daySize: CGFloat {
        popover ? max(JournalStyle.tool, JournalStyle.daySize) : JournalStyle.daySize
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 3) {
                Text(JournalDate.month(month)).font(JournalStyle.TypeStyle.action).lineLimit(1)
                    .minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if popover {
                    Button("今天") { onSelect(book.today) }.buttonStyle(.plain)
                        .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(height: JournalStyle.tool).journalHover().help("跳到今天")
                }
                calendarButton(JournalIcon.back, "上个月", -1)
                calendarButton(JournalIcon.forward, "下个月", 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3) {
                ForEach(Array("一二三四五六日"), id: \.self) { label in
                    Text(String(label)).font(.system(size: 12)).foregroundStyle(Color.quiet)
                        .frame(height: 23)
                }
                ForEach(Array(CalendarDay.monthGrid(containing: month).enumerated()), id: \.offset) { _, date in
                    if let date { dayButton(date) }
                    else { Color.clear.frame(height: daySize) }
                }
            }
        }
        .foregroundStyle(Color.ink)
        .onAppear { alignMonth() }
        .onChange(of: book.feed) { alignMonth() }
    }

    private func alignMonth() {
        month = book.feed.day.flatMap(CalendarDay.date) ?? Date()
    }

    private func calendarButton(_ icon: String, _ label: String, _ direction: Int) -> some View {
        ToolButton(icon: icon, label: label, size: 13) {
            let calendar = CalendarDay.calendar
            if let start = calendar.dateInterval(of: .month, for: month)?.start,
               let next = calendar.date(byAdding: .month, value: direction, to: start) { month = next }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let key = CalendarDay.key(date)
        let current = key == book.today
        let selected = book.feed.day == key
        return Button {
            onSelect(key)
        } label: {
            Text(String(CalendarDay.calendar.component(.day, from: date)))
                .font(.system(size: 13, weight: current || selected ? .bold : .regular, design: .rounded))
                .foregroundStyle(selected ? Color.onPine : current ? Color.onHoney : .ink)
                .frame(width: daySize, height: daySize)
                .background(selected ? Color.pine : current ? Color.honey : .clear, in: Circle())
                .overlay(alignment: .bottom) {
                    if book.days.contains(key) {
                        Circle().fill(selected ? Color.onPine : current ? Color.onHoney : .leaf).frame(width: 3.5, height: 3.5)
                            .offset(y: -1)
                    }
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).journalHover().accessibilityLabel(JournalDate.label(key, today: book.today))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(book.days.contains(key) ? "有记录" : "")
    }
}
