import SwiftUI
import JournalCore

/// A private letter from a previous entry. Replying adds a reference to the
/// local draft. It never posts an entry or sends anything outside the app.
struct MemoryLetter: View {
    @Environment(Notebook.self) private var book
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded: Request?
    @State private var reference: JournalReference?

    private struct Request: Equatable {
        let workspace: UUID
        let day: String
        let revision: Int
    }

    private var request: Request {
        Request(workspace: book.workspaceID, day: book.today, revision: book.libraryRevision)
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 510
            ScrollView {
                VStack(spacing: JournalStyle.Space.regular) {
                    if let deck = book.memoryDeck, let id = deck.current, let entry = book.referenceTarget(id) {
                        stationery(entry, compact: compact)
                            .id(id)
                            .transition(.opacity)
                        if deck.count > 1 { controls(deck).disabled(loaded != request) }
                        if book.readOnly {
                            Text("日记库只读，暂时无法回信。").font(.footnote).foregroundStyle(Color.quiet)
                        } else if !book.draft.text.isEmpty || !book.draft.media.isEmpty {
                            Text("回信会在现有草稿末尾加上这条日记的引用。")
                                .font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                        }
                    } else if loaded == request, book.memoryDeck?.count == 0 {
                        LetterPostage(day: book.today).frame(width: 156, height: 92)
                        Text("从第一封信开始")
                            .font(JournalStyle.TypeStyle.heading).accessibilityAddTraits(.isHeader)
                        Text("今天写下的日记，日后会在这里重逢。")
                            .font(.body).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                        if !book.readOnly {
                            Button("写记录") { book.compose() }.buttonStyle(JournalButton())
                                .accessibilityIdentifier("letter.compose")
                        }
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("正在翻找往日记录")
                    }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, JournalStyle.Space.small)
                .padding(.vertical, JournalStyle.Space.regular)
                .frame(maxWidth: .infinity, minHeight: min(520, bounds.size.height))
                .journalScrollContent()
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("letter.page")
        .sheet(item: $reference) { EntryReferenceReader(reference: $0) }
        .task(id: request) {
            let source = request
            let entries = book.entries, previous = book.memoryDeck
            let task = Task.detached(priority: .userInitiated) {
                try MemoryDeck(entries: entries, today: source.day, previous: previous)
            }
            let next = await withTaskCancellationHandler {
                try? await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, source == request, let next else { return }
            book.memoryDeck = next
            loaded = source
        }
    }

    private func controls(_ deck: MemoryDeck) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { book.memoryDeck?.advance() }
            } label: {
                Label("换一封", systemImage: JournalIcon.shuffle)
                    .font(JournalStyle.TypeStyle.action)
                    .foregroundStyle(Color.leaf)
                    .padding(.horizontal, JournalStyle.Space.medium)
                    .frame(minHeight: max(44, JournalStyle.actionHeight))
            }
            .buttonStyle(JournalActionStyle())
            .accessibilityIdentifier("letter.next")
            Text(verbatim: "\(deck.position + 1) / \(deck.count)")
                .font(JournalStyle.TypeStyle.count).monospacedDigit()
                .foregroundStyle(Color.quiet)
                .accessibilityLabel("第 \(deck.position + 1) 封，共 \(deck.count) 封")
        }
    }

    private func stationery(_ entry: JournalEntry, compact: Bool) -> some View {
        let paper = RoundedRectangle(cornerRadius: JournalStyle.Radius.button, style: .continuous)
        let inset = compact ? JournalStyle.Space.regular : JournalStyle.Space.section
        return VStack(alignment: .leading, spacing: compact ? JournalStyle.Space.regular : JournalStyle.Space.large) {
            heading(entry, compact: compact)
            dashedLine
            LetterExcerpt(entry: entry, compact: compact) { reference = JournalReference(entry.id) }
                .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
            HStack(spacing: JournalStyle.Space.tight) {
                Button { reference = JournalReference(entry.id) } label: {
                    HStack(spacing: JournalStyle.Space.tight) {
                        Text("读原文")
                        Image(systemName: JournalIcon.viewRecords).imageScale(.small)
                    }
                    .font(JournalStyle.TypeStyle.action)
                    .foregroundStyle(Color.leaf)
                    .padding(.horizontal, JournalStyle.Space.small)
                    .frame(minHeight: 44)
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityIdentifier("letter.original")
                Spacer(minLength: 0)
                Button {
                    guard book.canNavigate, !book.readOnly, book.referenceTarget(entry.id) != nil else { return }
                    book.select(.all, retainingSource: true)
                    book.quoteInDraft(entry.id)
                } label: {
                    Label("写回信", systemImage: "arrowshape.turn.up.left")
                }
                .buttonStyle(JournalButton())
                .disabled(!book.canNavigate || book.readOnly)
                .accessibilityIdentifier("letter.reply")
                .accessibilityHint("在日记草稿末尾加上原文引用，继续写下现在的想法")
                .help("引用到日记草稿，不会自动保存为记录")
            }
            .padding(.leading, -JournalStyle.Space.small)
        }
        .padding(.horizontal, inset)
        .padding(.vertical, compact ? JournalStyle.Space.regular : JournalStyle.Space.large)
        .background {
            paper.fill(Color.paper)
                .overlay { paper.strokeBorder(Color.hairline) }
                .shadow(color: Color.softShadow, radius: 8, y: 4)
        }
    }

    private var dashedLine: some View {
        GeometryReader { bounds in
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: bounds.size.width, y: 0))
            }
            .stroke(Color.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }

    private func heading(_ entry: JournalEntry, compact: Bool) -> some View {
        let postage = LetterPostage(day: entry.day)
            .frame(width: compact ? 112 : 168, height: compact ? 66 : 99)
        let date = LetterDate(day: entry.day, today: book.today, compact: compact)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: JournalStyle.Space.small) {
                date.fixedSize(horizontal: true, vertical: true)
                Spacer(minLength: 0)
                postage
            }
            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                postage.frame(maxWidth: .infinity, alignment: .trailing)
                date
            }
        }
    }
}

private struct LetterDate: View {
    let day: String
    let today: String
    let compact: Bool
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 28
    @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13

    var body: some View {
        let date = CalendarDay.date(day)
        let now = CalendarDay.date(today)
        let days = if let date, let now {
            CalendarDay.calendar.dateComponents([.day], from: date, to: now).day ?? 0
        } else { 0 }
        let anniversary = days > 0 && day.suffix(5) == today.suffix(5)
        return VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text(anniversary ? "往年今日" : "寄给现在的我")
                .font(.system(size: labelSize, weight: .medium)).tracking(2).foregroundStyle(Color.leaf)
            Text(verbatim: days > 0 ? "\(days) 天前" : "今天的来信")
                .font(.system(size: compact ? titleSize * 0.81 : titleSize, weight: .semibold, design: .serif))
                .foregroundStyle(Color.ink)
            Text(verbatim: day.replacingOccurrences(of: "-", with: ".") +
                 (compact ? "" : date.map { "  " + JournalDate.weekday($0) } ?? ""))
                .font(.system(size: labelSize).monospacedDigit()).foregroundStyle(Color.quiet)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("letter.date")
    }
}

private struct LetterExcerpt: View {
    let entry: JournalEntry
    let compact: Bool
    let read: () -> Void
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 20

    var body: some View {
        let sample = String(entry.text.prefix(640))
        let excerpt = MemoText.format(sample)
        return VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
            if !excerpt.isEmpty || entry.media.isEmpty {
                Text(verbatim: excerpt.isEmpty ? sample : excerpt)
                    .font(.system(size: compact ? fontSize * 0.9 : fontSize, design: .serif))
                    .lineLimit(entry.media.isEmpty ? 6 : 3)
                    .lineSpacing(compact ? 7 : 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("letter.text")
            }
            if let first = entry.media.first {
                Button(action: read) {
                    HStack(spacing: JournalStyle.Space.medium) {
                        JournalMediaThumbnail(media: first, maxPixelSize: 480)
                            .frame(width: 104, height: 78)
                            .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                        Text(verbatim: entry.mediaSummary)
                            .font(.footnote).foregroundStyle(Color.quiet)
                        Image(systemName: JournalIcon.forward).imageScale(.small).foregroundStyle(Color.quiet)
                    }
                    .padding(.trailing, JournalStyle.Space.small)
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityLabel("查看附件，\(entry.mediaSummary)")
                .accessibilityIdentifier("letter.media")
            }
        }
    }
}

/// Original two-ink landscape, drawn in a fixed coordinate system. The dated
/// cancellation crosses the edge of the stamp, never the letter itself.
private struct LetterPostage: View {
    let day: String

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 170, y: size.height / 100)
            var stamp = context
            stamp.translateBy(x: 82, y: 8)
            stamp.rotate(by: .degrees(5))
            stamp.drawLayer { layer in
                var edge = Path(CGRect(x: 0, y: 0, width: 84, height: 84))
                for index in stride(from: 3, through: 81, by: 6) {
                    let n = CGFloat(index)
                    for point in [CGPoint(x: n, y: 0), CGPoint(x: n, y: 84),
                                  CGPoint(x: 0, y: n), CGPoint(x: 84, y: n)] {
                        edge.addEllipse(in: CGRect(x: point.x - 1.7, y: point.y - 1.7, width: 3.4, height: 3.4))
                    }
                }
                layer.clip(to: Path(CGRect(x: 0, y: 0, width: 84, height: 84)))
                layer.fill(edge, with: .color(.selection), style: FillStyle(eoFill: true))
                layer.stroke(edge, with: .color(.leaf.opacity(0.38)), lineWidth: 0.8)
                let sky = Path(CGRect(x: 6, y: 6, width: 72, height: 72))
                layer.clip(to: sky)
                layer.fill(sky, with: .color(.canvas))
                landscape(in: &layer)
                layer.stroke(sky, with: .color(.leaf.opacity(0.4)), lineWidth: 1)
            }
            context.translateBy(x: 37, y: 47)
            context.rotate(by: .degrees(-11))
            context.opacity = 0.76
            let ink = GraphicsContext.Shading.color(Color.leaf)
            for radius in [31.0, 27.5] {
                context.stroke(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)),
                               with: ink, lineWidth: radius == 31 ? 1.4 : 0.6)
            }
            for y in [-7, 0, 7] {
                var wave = Path()
                wave.move(to: CGPoint(x: 34, y: y))
                wave.addCurve(to: CGPoint(x: 76, y: y),
                              control1: CGPoint(x: 49, y: y + 9), control2: CGPoint(x: 60, y: y - 9))
                context.stroke(wave, with: ink, lineWidth: 1.4)
            }
            for y in [-7.5, 7.5] {
                context.fill(Path(CGRect(x: -25, y: y, width: 50, height: 0.8)), with: ink)
            }
            let date = day.replacingOccurrences(of: "-", with: ".")
            context.draw(Text(verbatim: date).font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundColor(.leaf), at: .zero)
            context.draw(Text("蕉 记").font(.system(size: 9, weight: .bold)).foregroundColor(.leaf),
                         at: CGPoint(x: 0, y: -16))
            context.draw(Image(systemName: "leaf.fill").resizable(), in: CGRect(x: -5, y: 12, width: 10, height: 10))
        }
        .foregroundStyle(Color.leaf)
        .accessibilityHidden(true)
    }

    private func landscape(in context: inout GraphicsContext) {
        context.fill(Path(ellipseIn: CGRect(x: 42, y: 15, width: 21, height: 21)), with: .color(.honey))
        func ridge(_ points: [(CGFloat, CGFloat)]) -> Path {
            Path { path in
                path.move(to: CGPoint(x: 6, y: 78))
                for (x, y) in points { path.addLine(to: CGPoint(x: x, y: y)) }
                path.addLine(to: CGPoint(x: 78, y: 78))
                path.closeSubpath()
            }
        }
        context.fill(ridge([(6, 33), (21, 21), (39, 39), (49, 32), (62, 39), (78, 26)]),
                     with: .color(.leaf.opacity(0.32)))
        context.fill(ridge([(6, 44), (30, 35), (46, 47), (64, 32), (78, 37)]), with: .color(.leaf.opacity(0.62)))
        context.fill(Path(CGRect(x: 6, y: 47, width: 72, height: 31)), with: .color(.selection))
        for (y, width) in [(50, 22), (54, 11), (58, 18), (62, 6)] {
            context.fill(Path(CGRect(x: 52 - width / 2, y: y, width: width, height: 1)), with: .color(.honey))
        }
        context.fill(ridge([(6, 41), (18, 48), (43, 55), (6, 58), (6, 66), (36, 72), (53, 64), (78, 53)]),
                     with: .color(.pine))
        for (x, h) in [(63, 16), (69, 26), (74, 20)] {
            var tree = Path()
            tree.move(to: CGPoint(x: x, y: 61 - h))
            tree.addLine(to: CGPoint(x: x - 4, y: 62))
            tree.addLine(to: CGPoint(x: x + 4, y: 62))
            tree.closeSubpath()
            context.fill(tree, with: .color(.pine))
        }
    }
}
