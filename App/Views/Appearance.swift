import SwiftUI
import JournalCore

enum JournalDate {
    static func month(_ date: Date) -> String {
        let p = CalendarDay.calendar.dateComponents([.year, .month], from: date)
        return "\(p.year!)年\(p.month!)月"
    }

    static func heading(_ date: Date, year: Bool = false) -> String {
        let p = CalendarDay.calendar.dateComponents([.year, .month, .day], from: date)
        return (year ? "\(p.year!)年" : "") + "\(p.month!)月\(p.day!)日"
    }

    static func weekday(_ date: Date) -> String {
        "星期" + String(Array("日一二三四五六")[CalendarDay.calendar.component(.weekday, from: date) - 1])
    }

    static func clock(_ date: Date) -> String {
        let time = CalendarDay.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", time.hour!, time.minute!)
    }

    static func label(_ key: String, today: String) -> String {
        guard let date = CalendarDay.date(key) else { return key }
        let yesterday = CalendarDay.calendar.isDateInYesterday(date)
        let name = key == today ? "今天" : (yesterday ? "昨天" : "")
        return (name.isEmpty ? "" : name + "  ·  ") + heading(date, year: today.prefix(4) != key.prefix(4)) + "  " + weekday(date)
    }
}

struct JournalButton: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JournalStyle.TypeStyle.action)
            .foregroundStyle(primary ? Color.onPine : Color.leaf)
            .padding(.horizontal, JournalStyle.Space.regular).frame(minHeight: JournalStyle.actionHeight)
            .background(primary ? Color.pine : .selection, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
            .opacity(configuration.isPressed ? 0.7 : (enabled ? 1 : 0.55))
    }
}

struct ToolButton: View {
    let icon: String
    let label: String
    var active = false
    var size: CGFloat = 16
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .environment(\.locale, Locale(identifier: "en_US"))
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Color.leaf : .quiet)
                .frame(width: JournalStyle.tool, height: JournalStyle.tool)
                .background(active || hover ? Color.selection : .clear, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(label).accessibilityLabel(label)
    }
}

extension View {
    func sheetSize(_ width: CGFloat, _ height: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width, height: height)
        #else
        self
        #endif
    }

    func quietMenu() -> some View {
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

extension View {
    /// Attach inside the scrolling document, never to an editor's own scroll view.
    @ViewBuilder func journalScrollContent() -> some View {
        #if os(macOS)
        background(OverlayScroller().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct OverlayScroller: NSViewRepresentable {
    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let scroll = enclosingScrollView else { return }
            scroll.scrollerStyle = .overlay
            scroll.autohidesScrollers = true
            scroll.verticalScroller?.controlSize = .small
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ nsView: Marker, context: Context) {}
}
#endif
