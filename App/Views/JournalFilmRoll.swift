import SwiftUI
import JournalCore

/// A contact sheet of the library. Opening a source in the reader leaves the
/// journal's search, the current roll and its scroll position untouched.
struct JournalFilmRoll: View {
    @Environment(Notebook.self) private var book
    @Environment(\.colorScheme) private var scheme
    @State private var filter = FilmRollIndex.Filter.all
    @State private var month: String?
    @State private var result: FilmRollIndex?
    @State private var preview: Preview?
    @State private var source: JournalReference?

    private struct Request: Hashable {
        let revision: Int
        let filter: FilmRollIndex.Filter
    }

    private struct Preview: Identifiable {
        let id = UUID()
        let items: [JournalMedia]
        let start: JournalMediaView.Selection

        init(_ month: FilmRollIndex.Month, at index: Int) {
            items = month.frames.map(\.media)
            start = .init(index, in: items, editing: false, isMosaic: false)
        }
    }

    // The emulsion stays darker than the photographs in both appearances.
    private var backing: Color { scheme == .dark ? .onPine : .pine }
    private var lettering: Color { scheme == .dark ? .pine : .onPine }

    var body: some View {
        let request = Request(revision: book.libraryRevision, filter: filter)
        VStack(spacing: JournalStyle.Space.small) {
            filters
            if let result {
                if result.months.isEmpty {
                    ScrollView {
                        empty.journalScrollContent()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    contactSheet(result)
                        .id(month)
                }
            } else {
                ProgressView("正在整理相册…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filmroll.page")
        .task(id: request) {
            let snapshot = book.entries
            let job = Task.detached(priority: .userInitiated) {
                try FilmRollIndex(entries: snapshot, filter: request.filter)
            }
            let index = await withTaskCancellationHandler {
                try? await job.value
            } onCancel: { job.cancel() }
            guard !Task.isCancelled, let index else { return }
            if let month, !index.months.contains(where: { $0.id == month }) { self.month = nil }
            result = index
        }
        .onChange(of: book.libraryRevision) {
            // Do not retain media belonging to a removed entry or a previous workspace.
            preview = nil
            result = nil
        }
        .sheet(item: $source) { EntryReferenceReader(reference: $0) }
        #if os(iOS)
        .fullScreenCover(item: $preview) { MediaViewer(media: $0.items, start: $0.start) }
        #else
        .sheet(item: $preview) { MediaViewer(media: $0.items, start: $0.start) }
        #endif
    }

    private var filters: some View {
        HStack(spacing: JournalStyle.Space.tight) {
            ForEach(FilmRollIndex.Filter.allCases, id: \.self) { kind in
                let selected = filter == kind
                Button {
                    guard !selected else { return }
                    filter = kind
                    result = nil
                } label: {
                    Text(kind.title).font(JournalStyle.TypeStyle.label)
                        .foregroundStyle(selected ? Color.leaf : .quiet)
                        .frame(minWidth: 44, minHeight: JournalStyle.rowHeight)
                }
                .buttonStyle(JournalActionStyle(selected: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("filmroll." + kind.rawValue)
            }
            Spacer(minLength: 0)
            if let result, result.months.count > 1 {
                Menu {
                    Picker("按月份查看", selection: $month) {
                        Text("所有月份").tag(String?.none)
                        ForEach(result.months) { roll in
                            Text(roll.title).tag(Optional(roll.id))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    JournalMenuLabel(title: month ?? "所有月份", active: month != nil)
                        .monospacedDigit()
                }
                .quietMenu().help("按月份查看")
                .accessibilityIdentifier("filmroll.month")
            }
        }
    }

    private var empty: some View {
        let all = filter == .all
        return VStack(spacing: JournalStyle.Space.medium) {
            VStack(spacing: JournalStyle.Space.small) {
                perforations
                HStack(spacing: JournalStyle.Space.tight) {
                    ForEach(["mountain.2.fill", "sun.max.fill", "play.fill"], id: \.self) { symbol in
                        Image(systemName: symbol).font(.body)
                            .foregroundStyle(symbol == "sun.max.fill" ? Color.sunshine : .leaf)
                            .frame(width: 48, height: 40)
                            .background(Color.selection, in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                perforations
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(JournalStyle.Space.small)
            .background(backing, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
            .rotationEffect(.degrees(-5)).accessibilityHidden(true)
            .padding(.vertical, JournalStyle.Space.regular)
            Text(all ? "还没有照片或视频" : "还没有\(filter.title)")
                .font(JournalStyle.TypeStyle.section).accessibilityAddTraits(.isHeader)
            Text(all ? "写日记时，点照片按钮添加附件。相册会按日记的月份把它们放在一起。" : "切回「全部」查看其他附件。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 320)
            if !all {
                Button("查看全部") { filter = .all; result = nil }.buttonStyle(JournalButton(primary: false))
            } else if !book.readOnly {
                Button("写记录") { book.compose() }.buttonStyle(JournalButton(primary: false))
            }
        }
        .padding(JournalStyle.Space.regular).frame(maxWidth: .infinity)
        .accessibilityIdentifier("filmroll.empty")
    }

    private func contactSheet(_ index: FilmRollIndex) -> some View {
        GeometryReader { proxy in
            let columns = max(1, min(5, Int(proxy.size.width / 136)))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                    ForEach(index.months) { roll in
                        if month == nil || month == roll.id {
                            let count = roll.frames.count
                            let rows = (count + columns - 1) / columns
                            Section {
                                // Balance short rolls over adjacent strips instead
                                // of leaving a solitary, oversized final frame.
                                ForEach(0..<rows, id: \.self) { row in
                                    let start = (row * count + rows - 1) / rows
                                    let end = ((row + 1) * count + rows - 1) / rows
                                    strip(roll, frames: start..<end)
                                        // Row offsets repeat across monthly sections in a lazy stack.
                                        .id("\(roll.id)-\(row)")
                                }
                            } header: {
                                HStack(alignment: .firstTextBaseline, spacing: JournalStyle.Space.small) {
                                    Text(roll.title).font(JournalStyle.TypeStyle.section)
                                    Text("\(count) 项").font(JournalStyle.TypeStyle.label)
                                        .monospacedDigit().foregroundStyle(Color.quiet)
                                }
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                                .padding(.top, JournalStyle.Space.small)
                            }
                        }
                    }
                }
                .padding(.bottom, JournalStyle.Space.large)
                .journalScrollContent()
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func strip(_ roll: FilmRollIndex.Month, frames: Range<Int>) -> some View {
        VStack(spacing: 0) {
            perforations.padding(.bottom, JournalStyle.Space.small)
            HStack(spacing: JournalStyle.Space.small) {
                ForEach(frames, id: \.self) { slot in
                    let frame = roll.frames[slot]
                    VStack(spacing: 0) {
                        Button { preview = Preview(roll, at: slot) } label: {
                            Color.clear.aspectRatio(1.35, contentMode: .fit)
                                .overlay {
                                    JournalMediaThumbnail(media: frame.media, maxPixelSize: 600).id(frame.media)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Space.tight))
                        }
                        .buttonStyle(MediaThumbnailStyle(radius: JournalStyle.Space.tight))
                        .accessibilityLabel("\(frame.media.isVideo ? "播放视频" : "预览照片")，\(frame.day)，第 \(slot + 1) 项")
                        .accessibilityIdentifier("filmroll.open")
                        .help(frame.media.isVideo ? "播放视频" : "预览照片")

                        Button { source = JournalReference(frame.entryID) } label: {
                            HStack(spacing: JournalStyle.Space.tight) {
                                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 7))
                                Text(String(format: "%02d", slot + 1))
                                Spacer(minLength: 0)
                                Text(frame.day.suffix(5).replacingOccurrences(of: "-", with: "/"))
                                    .foregroundStyle(lettering)
                                Image(systemName: "arrow.up.right").font(.caption2)
                                    .foregroundStyle(lettering)
                            }
                            .lineLimit(1).font(JournalStyle.TypeStyle.caption.monospaced())
                            .padding(.horizontal, JournalStyle.Space.tight)
                            .foregroundStyle(Color.honey)
                            .frame(minHeight: JournalStyle.rowHeight)
                        }
                        .buttonStyle(JournalActionStyle(hover: lettering.opacity(0.1), pressed: lettering.opacity(0.18)))
                        .accessibilityLabel("查看 \(frame.day) 的原记录，第 \(slot + 1) 项")
                        .accessibilityIdentifier("filmroll.source")
                        .help("查看原记录")
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            perforations
        }
        .padding(.horizontal, JournalStyle.Space.medium)
        .padding(.vertical, JournalStyle.Space.small)
        .frame(maxWidth: frames.count == 1 ? 390 : .infinity)
        .background(backing, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
    }

    private var perforations: some View {
        Canvas { context, size in
            let n = max(2, Int(size.width / 18))
            let stride = (size.width - 8) / CGFloat(n - 1)
            for i in 0..<n {
                let rect = CGRect(x: CGFloat(i) * stride, y: 0, width: 8, height: size.height)
                let cutout: Color = scheme == .dark ? .pine.opacity(0.35) : .canvas
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(cutout))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

private extension FilmRollIndex.Filter {
    var title: String {
        switch self {
        case .all: "全部"
        case .photos: "照片"
        case .videos: "视频"
        }
    }
}

private extension FilmRollIndex.Month {
    var title: String {
        CalendarDay.date(id + "-01").map(JournalDate.month) ?? id
    }
}
