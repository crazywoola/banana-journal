import SwiftUI
import JournalCore

/// Each miniature is a single month button. The open month has full-sized,
/// individually accessible days, including days that have no entries yet.
struct WritingAlmanac: View {
    @Environment(Notebook.self) private var book
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var index: WritingAlmanacIndex?
    private typealias Month = WritingAlmanacIndex.Month
    private typealias Day = WritingAlmanacIndex.Day

    var body: some View {
        GeometryReader { geometry in
            if let index, let month = index.year.preferredMonth(book.almanacDay, today: book.today),
               let selection = month.preferredDay(book.almanacDay, today: book.today) {
                let split = geometry.size.width >= 660
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: JournalStyle.Space.regular) {
                            yearHeading(index, width: geometry.size.width) {
                                if !split { revealMonth(reader) }
                            }
                            let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: JournalStyle.Space.large))
                                               : AnyLayout(VStackLayout(spacing: JournalStyle.Space.regular))
                            layout {
                                overview(index.year, selected: month, width: geometry.size.width, split: split) { month in
                                    book.almanacDay = month.preferredDay(nil, today: book.today)?.id
                                    if !split { revealMonth(reader) }
                                }
                                calendar(month, selection: selection)
                                    .onChange(of: selection.id) { old, new in
                                        if !split, old.prefix(7) == new.prefix(7) { revealMonth(reader) }
                                    }
                                    .frame(maxWidth: split ? 362 : 420)
                                    .id("almanac.detail")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, JournalStyle.Space.large)
                        .journalScrollContent()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.never)
                }
            } else {
                ProgressView("正在翻阅年历…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("almanac.page")
        .foregroundStyle(Color.ink)
        .task(id: Revision(entries: book.libraryRevision, today: book.today)) {
            let entries = book.entries, today = book.today, chosen = book.almanacDay
            let task = Task.detached(priority: .userInitiated) {
                try WritingAlmanacIndex(entries: entries, today: today, selectedDay: chosen)
            }
            let updated = await withTaskCancellationHandler {
                try? await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, var updated else { return }
            // A date may have been chosen while a synced catalog was indexing.
            if let key = book.almanacDay, let year = Int(key.prefix(4)) { updated.show(year) }
            index = updated
        }
    }

    private struct Revision: Equatable {
        let entries: Int
        let today: String
    }

    private func revealMonth(_ reader: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            reader.scrollTo("almanac.detail", anchor: .top)
        }
    }

    private func move(to year: Int, day: String? = nil) {
        index?.show(year)
        let month = index?.year.preferredMonth(day, today: book.today)
        book.almanacDay = month?.preferredDay(day, today: book.today)?.id
    }

    private func yearHeading(_ index: WritingAlmanacIndex, width: CGFloat, reveal: @escaping () -> Void) -> some View {
        let year = index.year
        let previous = index.years.last { $0 < year.number }
        let next = index.years.first { $0 > year.number }
        return HStack(spacing: JournalStyle.Space.tight) {
            VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                Group {
                    let title = Text(verbatim: String(year.number)).font(JournalStyle.TypeStyle.date)
                    if index.years.count > 1 {
                        Menu {
                            ForEach(index.years.reversed(), id: \.self) { number in
                                Button { move(to: number) } label: {
                                    if number == year.number { Label("\(String(number)) 年", systemImage: "checkmark") }
                                    else { Text("\(String(number)) 年") }
                                }
                            }
                        } label: {
                            HStack(spacing: JournalStyle.Space.small) {
                                title
                                Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                            }
                        }
                        .quietMenu()
                    } else {
                        title
                    }
                }
                .foregroundStyle(Color.pine)
                .accessibilityIdentifier("almanac.year")
                .accessibilityLabel("\(String(year.number)) 年")
                Text(year.entries == 0 ? "今年还没有记录" : "写了 \(year.writtenDays) 天  ·  \(year.entries) 条")
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if width >= 340 {
                AlmanacSprig().frame(width: min(152, width * 0.19), height: 58)
            }
            Spacer(minLength: 0)
            Button {
                if let current = Int(book.today.prefix(4)) {
                    move(to: current, day: book.today)
                    reveal()
                }
            } label: {
                Text("今天").font(JournalStyle.TypeStyle.action).foregroundStyle(Color.pine)
                    .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: JournalStyle.tool)
            }
            .buttonStyle(JournalActionStyle(selected: true, radius: JournalStyle.tool / 2))
            .accessibilityIdentifier("almanac.today")
            if index.years.count > 1 {
                ToolButton(icon: JournalIcon.back, label: "上一年", size: 14) {
                    if let previous { move(to: previous) }
                }
                .disabled(previous == nil).accessibilityIdentifier("almanac.previous")
                ToolButton(icon: JournalIcon.forward, label: "下一年", size: 14) {
                    if let next { move(to: next) }
                }
                .disabled(next == nil).accessibilityIdentifier("almanac.next")
            }
        }
    }

    private func overview(_ year: WritingAlmanacIndex.Year, selected: Month, width: CGFloat,
                          split: Bool, select: @escaping (Month) -> Void) -> some View {
        let columns = !split && width >= 490 ? 6 : 4
        let wide = split && width >= 784
        let gap = wide ? JournalStyle.Space.medium : JournalStyle.Space.tight
        return VStack(spacing: JournalStyle.Space.medium) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: gap),
                                     count: columns), spacing: gap) {
                ForEach(year.months) { month in
                    let active = selected.id == month.id
                    Button { select(month) } label: {
                        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            HStack(spacing: JournalStyle.Space.tight) {
                                Text("\(month.id) 月").font(JournalStyle.TypeStyle.label)
                                    .foregroundStyle(active ? Color.pine : Color.quiet)
                                if active {
                                    Circle().fill(Color.honey).frame(width: 6, height: 6)
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.8)
                            miniature(month)
                                .frame(height: wide ? 66 : 48)
                        }
                        .frame(maxWidth: wide ? 77 : 56, alignment: .leading)
                        .padding(wide ? JournalStyle.Space.medium : JournalStyle.Space.small)
                        .frame(maxWidth: .infinity)
                        .background(active ? Color.selection.opacity(0.48) : .clear,
                                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                    }
                    .buttonStyle(JournalActionStyle(radius: JournalStyle.Radius.button))
                    .accessibilityIdentifier("almanac.month.\(month.id)")
                    .accessibilityLabel("\(month.id) 月")
                    .accessibilityValue("\(month.writtenDays) 天，\(month.entries) 条记录")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help("\(month.id) 月，写了 \(month.writtenDays) 天，共 \(month.entries) 条")
                }
            }
            HStack(spacing: JournalStyle.Space.medium) {
                Text("每日条数")
                ForEach([0, 1, 2, 4], id: \.self) { count in
                    HStack(spacing: JournalStyle.Space.tight) {
                        RoundedRectangle(cornerRadius: 2).fill(color(count)).frame(width: 10, height: 10)
                        Text(count == 4 ? "4+" : count == 2 ? "2–3" : String(count))
                    }
                }
            }
            .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
            .accessibilityElement(children: .ignore).accessibilityLabel("每一格代表一天，按记录数分为 0 条、1 条、2 至 3 条和 4 条以上")
        }
        .frame(maxWidth: .infinity)
    }

    private func color(_ count: Int) -> Color {
        switch count {
        case 0: .hairline
        case 1: .leaf.opacity(0.32)
        case 2...3: .leaf.opacity(scheme == .dark ? 0.70 : 0.57)
        default: .leaf
        }
    }

    private func miniature(_ month: Month) -> some View {
        Canvas { context, size in
            let step = min(size.width / 7, size.height / 6)
            for (position, day) in month.days.enumerated() {
                let cell = month.offset + position
                let rect = CGRect(x: CGFloat(cell % 7) * step, y: CGFloat(cell / 7) * step,
                                  width: step * 0.81, height: step * 0.81)
                context.fill(Path(roundedRect: rect, cornerRadius: step * 0.2), with: .color(color(day.count)))
            }
        }
        .accessibilityHidden(true)
    }

    private func calendar(_ month: Month, selection: Day) -> some View {
        VStack(spacing: JournalStyle.Space.medium) {
            HStack {
                Text("\(month.id) 月").font(JournalStyle.TypeStyle.section).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("\(month.writtenDays) 天  ·  \(month.entries) 条")
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
            }
            .padding(.horizontal, JournalStyle.Space.small)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
                ForEach(Array("一二三四五六日"), id: \.self) { name in
                    Text(String(name)).font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.hint)
                        .padding(.bottom, JournalStyle.Space.tight).accessibilityHidden(true)
                }
                ForEach(0..<month.offset, id: \.self) { _ in Color.clear.frame(height: rowHeight) }
                ForEach(month.days) { day in dayButton(day, selected: day.id == selection.id) }
            }
            Divider().overlay(Color.hairline)
            preview(selection)
        }
        .padding(JournalStyle.Space.medium)
        .padding(.top, JournalStyle.Space.tight)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: JournalStyle.Radius.card).strokeBorder(Color.hairline) }
    }

    private var rowHeight: CGFloat {
        #if os(macOS)
        36
        #else
        44
        #endif
    }

    private func dayButton(_ day: Day, selected: Bool) -> some View {
        let today = day.id == book.today
        let fill: Color = selected ? .honey : day.count == 0 ? .clear : color(day.count)
        let solid = day.count >= 4 || (scheme == .dark && day.count >= 2)
        let tint: Color = selected ? .onHoney : solid ? .onPine : .ink
        return Button { book.almanacDay = day.id } label: {
            Text(String(day.number))
                .font(.system(size: 14, weight: day.count > 0 || selected || today ? .semibold : .regular,
                              design: .rounded))
                .monospacedDigit().foregroundStyle(tint)
                .frame(width: 31, height: 31)
                .background(fill, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
                .overlay {
                    if today { RoundedRectangle(cornerRadius: JournalStyle.Radius.row).strokeBorder(Color.sunshine) }
                }
                .frame(maxWidth: .infinity, minHeight: rowHeight)
        }
        .buttonStyle(JournalActionStyle())
        .accessibilityIdentifier("almanac.day." + day.id)
        .accessibilityLabel(JournalDate.label(day.id, today: book.today))
        .accessibilityValue("\(day.count) 条记录")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(day.id)，\(day.count) 条记录")
    }

    private func preview(_ day: Day) -> some View {
        let entry = day.latestID.flatMap(book.referenceTarget)
        let heading = JournalDate.label(day.id, today: book.today)
        return Button {
            book.select(.day(day.id), retainingSource: true)
        } label: {
            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                HStack {
                    Text(heading).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    Text(day.count > 0 ? "\(day.count) 条" : "打开日记")
                    Image(systemName: JournalIcon.viewRecords)
                }
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                if let entry {
                    Text(verbatim: entry.text.isEmpty ? "\(entry.media.count) 个附件" : TopicGraph.excerpt(entry.text))
                        .lineSpacing(3).lineLimit(3)
                } else {
                    Text("这一天还没有记录。")
                }
            }
            .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(JournalStyle.Space.small)
        }
        .buttonStyle(JournalActionStyle())
        .accessibilityIdentifier("almanac.open")
        .accessibilityHint("打开当天日记")
    }
}

/// A small pressed sprig on the year heading, drawn in the journal palette.
private struct AlmanacSprig: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 160, size.height / 62)
            context.translateBy(x: 0, y: (size.height - scale * 62) / 2)
            context.scaleBy(x: scale, y: scale)
            var stem = Path()
            stem.move(to: CGPoint(x: 3, y: 48))
            stem.addCurve(to: CGPoint(x: 138, y: 18), control1: CGPoint(x: 46, y: 50),
                          control2: CGPoint(x: 94, y: 40))
            context.stroke(stem, with: .color(.leaf), lineWidth: 1.2)
            for (x, y, angle, length) in [(29.0, 48.0, -125.0, 32.0), (47, 46, -76, 39),
                                          (56, 45, 22, 39), (77, 40, -61, 42), (91, 37, 14, 42),
                                          (109, 31, -62, 32), (120, 26, 9, 34), (133, 20, -34, 29)] {
                var pen = context
                pen.translateBy(x: x, y: y)
                pen.rotate(by: .degrees(angle))
                var leaf = Path()
                leaf.move(to: .zero)
                leaf.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: length * 0.5, y: -13))
                leaf.addQuadCurve(to: .zero, control: CGPoint(x: length * 0.52, y: 11))
                pen.fill(leaf, with: .color(Color.leaf.opacity(angle < -50 ? 0.62 : 0.86)))
                pen.stroke(Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: length * 0.8, y: -1)) },
                           with: .color(Color.canvas.opacity(0.6)), lineWidth: 0.75)
            }
            for (x, y) in [(23.0, 18.0), (32, 24), (105, 10)] {
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 8, height: 8)), with: .color(.honey))
            }
        }
        .accessibilityHidden(true)
    }
}
