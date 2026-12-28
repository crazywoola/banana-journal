import SwiftUI
import JournalCore

struct ReviewPanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var week: WeekReview?
    #if os(iOS)
    @State private var summaryHeight: CGFloat = 424

    private var preferredHeight: CGFloat {
        let header = JournalStyle.Space.regular + JournalStyle.tool + JournalStyle.Space.small
        let footer = JournalStyle.Space.regular + JournalStyle.actionHeight + JournalStyle.sheetInset
        return header + summaryHeight + footer
    }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            JournalSheetHeader(title: "一周回顾") { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset)
                .padding(.top, JournalStyle.Space.regular)
                .padding(.bottom, JournalStyle.Space.small)
            if let week {
                #if os(macOS)
                // Seven days and at most four topics fit at their natural height.
                // Keep the footer outside the document, including on short phones.
                summary(week)
                #else
                ScrollView {
                    summary(week)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            if height > 0 { summaryHeight = height.rounded(.up) }
                        }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                #endif
                footer(week)
            } else {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 240)
            }
        }
        .foregroundStyle(Color.ink)
        #if os(macOS)
        .frame(width: JournalStyle.Review.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.canvas)
        #else
        .frame(maxWidth: JournalStyle.Review.width, maxHeight: .infinity, alignment: .top)
        .presentationBackground(Color.canvas)
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(preferredHeight), .large])
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.panel")
        .task(id: book.today) {
            let entries = book.entries
            let result = await Task.detached { WeekReview(entries: entries) }.value
            if !Task.isCancelled { week = result }
        }
    }

    private func summary(_ week: WeekReview) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
            Text(overview(week))
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                .fixedSize(horizontal: false, vertical: true)
            chart(week)
            if !week.topics.isEmpty {
                VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
                    Text("常写主题").font(JournalStyle.TypeStyle.action)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(week.topics, id: \.self) { name in
                        Button { book.select(.topic(name)) } label: {
                            HStack(spacing: JournalStyle.Space.small) {
                                Image(systemName: book.taggedNames.contains(name) ? JournalIcon.tag : JournalIcon.link)
                                    .frame(width: 18).foregroundStyle(Color.leaf)
                                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: JournalIcon.viewRecords)
                                    .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                            }
                            .font(JournalStyle.TypeStyle.body)
                            .frame(minHeight: JournalStyle.rowHeight)
                            .padding(.horizontal, JournalStyle.Space.small)
                        }
                        .buttonStyle(JournalActionStyle()).help(name)
                        .accessibilityLabel(name).accessibilityIdentifier("review.topic." + name)
                    }
                }
            }
        }
        .padding(.horizontal, JournalStyle.sheetInset)
        .padding(.bottom, JournalStyle.Space.regular)
    }

    private func overview(_ week: WeekReview) -> String {
        if week.total == 0 { return "最近 7 天还没有记录。" }
        let activity = "最近 7 天写了 \(week.total) 条记录"
        return week.pending == 0 ? activity + "。" : activity + "，其中 \(week.pending) 条有未完成的待办。"
    }

    private func chart(_ week: WeekReview) -> some View {
        let peak = max(1, week.days.map(\.count).max() ?? 0)
        return HStack(spacing: JournalStyle.Space.tight) {
            ForEach(week.days) { day in
                let today = day.id == book.today
                let height = JournalStyle.Review.plotHeight * CGFloat(day.count) / CGFloat(peak)
                Button { book.select(.day(day.id)) } label: {
                    VStack(spacing: JournalStyle.Space.small) {
                        // Equal hit areas include the blank space above shorter bars.
                        VStack(spacing: JournalStyle.Space.tight) {
                            Text(String(day.count)).monospacedDigit()
                                .foregroundStyle(day.count == 0 ? Color.hint : .ink)
                            RoundedRectangle(cornerRadius: JournalStyle.Radius.tool / 2, style: .continuous)
                                .fill(day.count == 0 ? Color.hairline : today ? .sunshine : .leaf)
                                .frame(maxWidth: JournalStyle.Review.barWidth)
                                .frame(height: max(4, height))
                        }
                        .frame(height: JournalStyle.Review.plotHeight + JournalStyle.Space.large, alignment: .bottom)
                        Text(String(day.id.suffix(5)).replacingOccurrences(of: "-", with: "/"))
                            .font(.system(size: 11, weight: today ? .semibold : .regular, design: .rounded))
                            .foregroundStyle(today ? Color.ink : .quiet)
                    }
                    .font(JournalStyle.TypeStyle.caption).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, JournalStyle.Space.small)
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityLabel("\(day.id)，\(day.count) 条")
                .accessibilityIdentifier("review.day." + day.id)
                .help("查看 \(day.id) 的记录")
            }
        }
        .padding(JournalStyle.Space.small)
        .paperSurface(radius: JournalStyle.Radius.card)
        .accessibilityElement(children: .contain).accessibilityIdentifier("review.chart")
    }

    private func footer(_ week: WeekReview) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: JournalStyle.Space.medium) {
                Text("这周，最想记住哪件事？")
                    .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).fixedSize()
                Spacer(minLength: 0)
                compose(week).fixedSize()
            }
            compose(week)
        }
        .padding(.top, JournalStyle.Space.regular)
        .padding(.bottom, JournalStyle.sheetInset)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
        .padding(.horizontal, JournalStyle.sheetInset)
    }

    private func compose(_ week: WeekReview) -> some View {
        let title = book.draft.text.isEmpty ? "写一篇周记" : "把提纲追加到草稿"
        return Button {
            if !book.draft.text.isEmpty { book.draft.text += "\n\n" }
            book.draft.text += week.writingPrompt
            if book.draft.day == nil { book.draft.day = book.today }
            book.compose()
        } label: {
            Label(title, systemImage: JournalIcon.compose).frame(maxWidth: .infinity)
        }
        .buttonStyle(JournalButton()).disabled(book.readOnly || book.editing != nil || book.mediaImports > 0)
        .accessibilityLabel(title).accessibilityIdentifier("review.compose")
    }
}
