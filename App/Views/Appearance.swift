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

// Keep pointer state on the rendered label. A style can be inherited by a
// whole group of buttons, but a hover belongs to exactly one of those buttons.
private struct ControlSurface: ViewModifier {
    let base: Color
    let hover, pressed: Color
    let isPressed: Bool
    let radius: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let feedback = isPressed ? pressed : hovering ? hover : .clear
        content
            .contentShape(Rectangle())
            .background {
                shape.fill(base)
                    .overlay { shape.fill(enabled ? feedback : .clear) }
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: hovering)
            }
            .opacity(enabled ? 1 : 0.5)
            .onHover { hovering = $0 }
    }
}

struct JournalButton: ButtonStyle {
    var primary = true

    func makeBody(configuration: Configuration) -> some View {
        let tint = primary ? Color.onPine : .leaf
        configuration.label
            .font(JournalStyle.TypeStyle.action)
            .foregroundStyle(tint)
            .padding(.horizontal, JournalStyle.Space.regular).frame(minHeight: JournalStyle.actionHeight)
            .modifier(ControlSurface(base: primary ? .pine : .selection,
                                     hover: tint.opacity(0.08), pressed: tint.opacity(0.16),
                                     isPressed: configuration.isPressed, radius: JournalStyle.Radius.button))
    }
}

/// A quiet control inherits its label's spacing and foreground color.
struct JournalActionStyle: ButtonStyle {
    var selected = false
    var radius = JournalStyle.Radius.tool
    var hover = Color.hover
    var pressed = Color.pressed

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ControlSurface(base: selected ? .selection : .clear,
                                                    hover: hover, pressed: pressed,
                                                    isPressed: configuration.isPressed, radius: radius))
    }
}

struct ToolButton: View {
    let icon: String
    let label: String
    var active = false
    var size: CGFloat = 16
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            JournalMenuIcon(icon: icon, size: size, active: active)
        }
        .buttonStyle(JournalActionStyle(selected: active))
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

private struct PaperSurface: View {
    let focused: Bool
    let radius: CGFloat
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The paper stops inside the outline, including its antialiased corners.
        // Use two full pixels on a 1x Mac display and three on Retina.
        let inset: CGFloat = focused ? max(1.5, 2 / scale) : 1
        shape.fill(focused ? Color.leaf : .hairline)
            .overlay { shape.inset(by: inset).fill(Color.paper) }
            .allowsHitTesting(false)
    }
}

extension View {
    func paperSurface(focused: Bool = false, radius: CGFloat = JournalStyle.Radius.row) -> some View {
        background { PaperSurface(focused: focused, radius: radius) }
    }

    func journalField(focused: Bool, trailing: CGFloat = JournalStyle.Space.medium) -> some View {
        textFieldStyle(.plain).font(JournalStyle.TypeStyle.body).foregroundStyle(Color.ink)
            .padding(.leading, JournalStyle.Space.medium).padding(.trailing, trailing)
            .frame(minHeight: JournalStyle.fieldHeight)
            .paperSurface(focused: focused)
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
                .focused(focused)
                .onSubmit { focused.wrappedValue = false }
                .accessibilityIdentifier(identifier ?? title)
                #if os(macOS)
                .focusEffectDisabled()
                .onExitCommand { text = ""; focused.wrappedValue = false }
                #else
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
            #if os(macOS)
            // Keep the native field editor at the same width when the shortcut
            // disappears on focus and the clear button appears on first input.
            ZStack { accessory }.frame(width: JournalStyle.tool, height: JournalStyle.tool)
            #else
            accessory
            #endif
        }
        .journalField(focused: focused.wrappedValue, trailing: JournalStyle.Space.tight)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focused.wrappedValue = true })
    }

    @ViewBuilder private var accessory: some View {
        if !text.isEmpty {
            ToolButton(icon: JournalIcon.clear, label: "清除搜索", size: 14) {
                text = ""
                focused.wrappedValue = true
            }
        } else if let hint, !focused.wrappedValue {
            Text(verbatim: hint).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                .padding(.horizontal, 5).frame(height: 21)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
        }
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
                    }
                    .buttonStyle(JournalActionStyle(selected: mood == item.emoji)).accessibilityLabel(item.name)
                    .accessibilityAddTraits(mood == item.emoji ? .isSelected : [])
                }
            }
            if mood != nil {
                Button { mood = nil; close() } label: {
                    Text("清除心情").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                }
                .buttonStyle(JournalActionStyle())
            }
        }
        .journalPopover()
    }
}

struct JournalPageEmpty: View {
    let title: String
    let detail: String
    let icon: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: JournalStyle.Space.small) {
            Image(systemName: icon).font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.leaf).frame(width: 52, height: 52)
                .background(Color.selection, in: Circle())
                .padding(.bottom, JournalStyle.Space.tight).accessibilityHidden(true)
            Text(title).font(JournalStyle.TypeStyle.section).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(JournalStyle.TypeStyle.body).lineSpacing(3)
                .foregroundStyle(Color.quiet).frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(JournalButton(primary: false))
                    .padding(.top, JournalStyle.Space.small)
            }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(JournalStyle.Space.regular).frame(maxWidth: .infinity)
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

extension View {
    func journalHover(_ color: Color = .hover, selected: Bool = false) -> some View {
        modifier(ControlSurface(base: selected ? .selection : .clear, hover: color, pressed: .clear,
                                isPressed: false, radius: JournalStyle.Radius.tool))
    }

    func sheetSize(_ width: CGFloat, _ height: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width, height: height).background(Color.canvas)
        #else
        background(Color.canvas).presentationBackground(Color.canvas)
            .presentationDragIndicator(.visible)
        #endif
    }

    func journalPopover(compactHeight: PresentationAdaptation = .popover) -> some View {
        padding(JournalStyle.Space.regular)
            .foregroundStyle(Color.ink).tint(Color.leaf)
            .background(Color.paper).presentationBackground(Color.paper)
            .presentationCompactAdaptation(horizontal: .popover, vertical: compactHeight)
    }

    func quietMenu(selected: Bool = false) -> some View {
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).menuOrder(.fixed)
            .journalHover(selected: selected)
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
