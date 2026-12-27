import SwiftUI
import JournalCore

struct CalendarPanel: View {
    @Environment(Notebook.self) private var book
    @State private var month = Date()
    var onSelect: (String) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 3) {
                Text(JournalDate.month(month)).font(JournalStyle.TypeStyle.action)
                Spacer()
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
                    else { Color.clear.frame(height: 26) }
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
        Button {
            if let next = CalendarDay.calendar.date(byAdding: .month, value: direction, to: month) { month = next }
        } label: {
            Image(systemName: icon).font(JournalStyle.TypeStyle.caption)
                .frame(width: 24, height: 24).foregroundStyle(Color.quiet).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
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
                .frame(width: 26, height: 26)
                .background(selected ? Color.pine : current ? Color.honey : .clear, in: Circle())
                .overlay(alignment: .bottom) {
                    if book.days.contains(key) {
                        Circle().fill(selected ? Color.onPine : current ? Color.onHoney : .leaf).frame(width: 3.5, height: 3.5)
                            .offset(y: -1)
                    }
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(JournalDate.label(key, today: book.today))
        .accessibilityValue(book.days.contains(key) ? "有记录" : "")
    }
}
