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
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            JournalMenuIcon(icon: icon, size: size, active: active)
        }
        .buttonStyle(.plain).journalHover().opacity(enabled ? 1 : 0.5)
        .help(label).accessibilityLabel(label)
    }
}

/// Icon-only actions and menus have the same hit target. Only text menus
/// disclose with an arrow, so the system menu indicator never appears twice.
struct JournalMenuIcon: View {
    let icon: String
    var size: CGFloat = 15
    var active = false

    var body: some View {
        Image(systemName: icon)
            .environment(\.locale, Locale(identifier: "en_US"))
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(active ? Color.leaf : .quiet)
            .frame(width: JournalStyle.tool, height: JournalStyle.tool)
            .background(active ? Color.selection : .clear,
                        in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
            .contentShape(Rectangle())
    }
}

struct JournalMenuLabel: View {
    let title: String
    var icon: String?
    var active = false
    var fillsWidth = false
    var iconColor: Color?

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).foregroundStyle(iconColor ?? (active ? .leaf : .quiet))
            }
            Text(verbatim: title).lineLimit(1).truncationMode(.middle)
            if fillsWidth { Spacer(minLength: 0) }
            Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                .foregroundStyle(active ? Color.leaf : .hint).accessibilityHidden(true)
        }
        .font(JournalStyle.TypeStyle.label)
        .foregroundStyle(active ? Color.leaf : .quiet)
        .padding(.horizontal, JournalStyle.Space.small)
        .frame(minHeight: JournalStyle.tool)
        .background(active ? Color.selection : .clear,
                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
        .contentShape(Rectangle())
    }
}

struct JournalSheetHeader: View {
    let title: String
    var close: () -> Void

    var body: some View {
        HStack(spacing: JournalStyle.Space.medium) {
            Text(verbatim: title).font(JournalStyle.TypeStyle.sheetTitle)
                .foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            ToolButton(icon: JournalIcon.close, label: "关闭", action: close)
        }
    }
}

struct JournalSearchField: View {
    let title: String
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    var identifier: String?
    var hint: String?

    var body: some View {
        HStack(spacing: JournalStyle.Space.small) {
            Image(systemName: JournalIcon.search).foregroundStyle(focused.wrappedValue ? Color.leaf : .hint)
                .accessibilityHidden(true)
            TextField(title, text: $text, prompt: Text(verbatim: title).foregroundColor(.hint))
                .textFieldStyle(.plain)
                .foregroundStyle(Color.ink)
                .focused(focused)
                .onSubmit { focused.wrappedValue = false }
                .accessibilityIdentifier(identifier ?? title)
                #if os(macOS)
                .onExitCommand { text = ""; focused.wrappedValue = false }
                #else
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
            if !text.isEmpty {
                ToolButton(icon: JournalIcon.clear, label: "清除搜索", size: 14) {
                    text = ""
                    focused.wrappedValue = true
                }
            } else if let hint, !focused.wrappedValue {
                Text(verbatim: hint).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.hint)
                    .padding(.trailing, JournalStyle.Space.small).accessibilityHidden(true)
            }
        }
        .font(JournalStyle.TypeStyle.body)
        .padding(.leading, JournalStyle.Space.medium).padding(.trailing, JournalStyle.Space.tight)
        .frame(minHeight: JournalStyle.searchHeight)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.row)
            .strokeBorder(focused.wrappedValue ? Color.leaf : .hairline).allowsHitTesting(false))
    }
}

struct JournalMoodPicker: View {
    @Binding var mood: String?
    var close: () -> Void

    var body: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.tight) {
                ForEach(JournalMood.all, id: \.emoji) { item in
                    Button { mood = item.emoji; close() } label: {
                        VStack(spacing: 6) {
                            Text(item.emoji).font(.system(size: 24))
                            Text(item.name).font(JournalStyle.TypeStyle.caption)
                                .foregroundStyle(mood == item.emoji ? Color.leaf : .quiet)
                        }
                        .frame(width: 40, height: 58)
                        .background(mood == item.emoji ? Color.selection : .clear,
                                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).journalHover().accessibilityLabel(item.name)
                    .accessibilityAddTraits(mood == item.emoji ? .isSelected : [])
                }
            }
            if mood != nil {
                Button("清除心情") { mood = nil; close() }
                    .buttonStyle(.plain).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
            }
        }
        .journalPopover()
    }
}

struct JournalCount: View {
    let value: Int
    var active = false

    var body: some View {
        Text(String(value)).font(JournalStyle.TypeStyle.count).monospacedDigit()
            .foregroundStyle(active ? Color.leaf : .quiet)
            .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 21)
            .background(active ? Color.paper : .panel, in: Capsule())
    }
}

private struct JournalHover: ViewModifier {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    let color: Color

    func body(content: Content) -> some View {
        content.background(hovering && enabled ? color : .clear,
                           in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
            .onHover { hovering = $0 }
    }
}

extension View {
    func journalHover(_ color: Color = .selection) -> some View {
        modifier(JournalHover(color: color))
    }

    func sheetSize(_ width: CGFloat, _ height: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width, height: height).background(Color.canvas)
        #else
        background(Color.canvas).presentationBackground(Color.canvas)
            .presentationDragIndicator(.visible)
        #endif
    }

    func journalPopover() -> some View {
        padding(JournalStyle.Space.regular)
            .foregroundStyle(Color.ink).tint(Color.leaf)
            .background(Color.paper).presentationBackground(Color.paper)
            .presentationCompactAdaptation(.popover)
    }

    func quietMenu() -> some View {
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).menuOrder(.fixed).journalHover()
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
