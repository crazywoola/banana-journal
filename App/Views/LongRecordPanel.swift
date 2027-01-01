import SwiftUI
import JournalCore

/// The original and the generated draft stay separate for the entire review.
struct LongRecordPanel: View {
    let entry: JournalEntry
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var plan: LongRecordPlan?
    @State private var expanded = false
    @State private var destination = InsightPreferences()
    @State private var configured = false
    @State private var settingKey = false
    @State private var issue: String?
    @State private var request: Task<Void, Never>?
    @State private var completed = 0
    @State private var result = ""
    @State private var editing = false
    @State private var draft = ""
    @State private var discardingEdit = false
    @State private var saved = false
    @State private var discarding = false
    @FocusState private var typing: Bool

    private var busy: Bool { request != nil }
    private var reviewing: Bool { editing || !result.isEmpty }
    private var blank: Bool { (editing ? draft : result).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            JournalSheetHeader(title: "AI 整理", close: close)
                .padding(.horizontal, JournalStyle.sheetInset)
                .padding(.top, JournalStyle.Space.regular)
                .padding(.bottom, JournalStyle.Space.medium)
            if let plan {
                if expanded {
                    AIOriginalReader(day: plan.day, count: plan.characterCount, segments: plan.segments) {
                        expanded = false
                    }
                } else {
                    if editing { editor } else { review(plan) }
                    Divider()
                    VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                        if let issue {
                            Text(issue).font(JournalStyle.TypeStyle.body).foregroundStyle(Color.caution)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        controls(plan)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, JournalStyle.sheetInset)
                    .padding(.top, JournalStyle.Space.regular)
                    .padding(.bottom, JournalStyle.sheetInset)
                }
            } else if let issue {
                ContentUnavailableView {
                    Label("暂时无法整理", systemImage: JournalIcon.warning)
                } description: {
                    Text(issue)
                } actions: {
                    Button("返回记录") { dismiss() }.buttonStyle(JournalButton(primary: false))
                }
            } else {
                ProgressView("正在检查原文…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Color.ink).tint(Color.leaf)
        .sheetSize(552, 594)
        .sheet(isPresented: $settingKey, onDismiss: checkKey) { KeyPanel() }
        .interactiveDismissDisabled(busy || (reviewing && !saved))
        .confirmationDialog("丢弃未保存的整理稿？", isPresented: $discarding, titleVisibility: .visible) {
            Button("丢弃并关闭", role: .destructive) { dismiss() }
        }
        .task {
            guard plan == nil else { return }
            checkKey()
            do {
                let prepared = try await Task.detached(priority: .userInitiated) { [entry] in
                    try LongRecordPlan(entry: entry)
                }.value
                if !Task.isCancelled { plan = prepared }
            } catch { show(error) }
        }
        .onDisappear { request?.cancel() }
    }

    private func review(_ plan: LongRecordPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                if !reviewing {
                    Text("把长记录整理成标题、摘要和分节要点。")
                        .font(JournalStyle.TypeStyle.section).lineSpacing(3)
                }
                source(plan)
                if reviewing { outline } else { disclosure(plan) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.bottom, JournalStyle.Space.regular)
            .journalScrollContent()
        }
        .id(reviewing)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func source(_ plan: LongRecordPlan) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack(spacing: JournalStyle.Space.tight) {
                Text(verbatim: entry.day + "  ·  " + plan.characterCount.formatted() + " 字")
                    .monospacedDigit().foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                AIOriginalButton { expanded = true }
                    .disabled(busy).padding(.trailing, -JournalStyle.Space.small)
            }
            .font(JournalStyle.TypeStyle.label)
            Text(verbatim: String(entry.text.prefix(560))).lineLimit(reviewing ? 2 : 9)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(JournalStyle.TypeStyle.body).lineSpacing(4)
        .padding(.horizontal, JournalStyle.Space.regular)
        .padding(.top, JournalStyle.Space.small).padding(.bottom, JournalStyle.Space.regular)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
    }

    private func disclosure(_ plan: LongRecordPlan) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Label("保留原文，整理稿可修改后另存", systemImage: JournalIcon.organizeAI)
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
            Text(plan.segments.count == 1
                 ? "只发送这条记录的日期和全文，不发送附件或其他记录。"
                 : "依次发送日期和 \(plan.segments.count) 段正文，最后用各段摘要生成全文概览。附件不发送。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(4)
        }
    }

    private var outline: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            Label("整理稿", systemImage: JournalIcon.organizeAI)
                .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
            MarkdownBody(text: result.replacingOccurrences(of: "\n\n", with: "\n"), onTopic: { _ in }, onReference: { _ in }, onToggleTask: nil)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: destination.provider.rawValue + " · " + destination.model)
                .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(JournalStyle.Space.regular)
        .paperSurface(radius: JournalStyle.Radius.card)
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.card).strokeBorder(Color.leaf.opacity(0.5)))
    }

    private var editor: some View {
        TextEditor(text: $draft)
            .font(.system(size: JournalStyle.editorSize)).lineSpacing(4)
            .scrollContentBackground(.hidden).focused($typing)
            .padding(JournalStyle.Space.medium)
            .paperSurface(focused: true, radius: JournalStyle.Radius.card)
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.bottom, JournalStyle.Space.regular)
            .accessibilityLabel("修改整理稿")
            .onAppear { typing = true }
    }

    @ViewBuilder private func controls(_ plan: LongRecordPlan) -> some View {
        if saved {
            HStack {
                Label("已另存到今天", systemImage: JournalIcon.success).foregroundStyle(Color.leaf)
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(JournalButton())
            }
        } else if editing {
            HStack {
                Button("取消修改") {
                    if draft == result { finishEditing() }
                    else { discardingEdit = true }
                }
                    .buttonStyle(JournalButton(primary: false))
                    .confirmationDialog("放弃这次修改？", isPresented: $discardingEdit, titleVisibility: .visible) {
                        Button("放弃修改", role: .destructive) { finishEditing() }
                        Button("继续修改", role: .cancel) {}
                    }
                Spacer()
                Button("完成修改") { result = draft; finishEditing() }
                    .buttonStyle(JournalButton()).disabled(blank)
            }
        } else if reviewing {
            HStack(spacing: JournalStyle.Space.small) {
                Button { draft = result; editing = true } label: { Label("修改", systemImage: JournalIcon.edit) }
                    .buttonStyle(JournalButton(primary: false))
                Spacer(minLength: 0)
                Button("另存为新记录", action: save).buttonStyle(JournalButton())
                    .disabled(blank).accessibilityIdentifier("organize.save")
            }
        } else if busy {
            HStack(spacing: JournalStyle.Space.medium) {
                VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                    Text("正在整理 · \(min(completed + 1, plan.requestCount)) / \(plan.requestCount)")
                        .font(JournalStyle.TypeStyle.label).monospacedDigit()
                    ProgressView(value: Double(completed), total: Double(plan.requestCount))
                        .progressViewStyle(.linear)
                }
                Button("取消请求", action: cancel).buttonStyle(JournalButton(primary: false)).fixedSize()
            }
        } else {
            Button { settingKey = true } label: {
                HStack(spacing: JournalStyle.Space.small) {
                    Text(verbatim: destination.provider.rawValue + " · " + destination.model)
                        .multilineTextAlignment(.leading).lineLimit(2).truncationMode(.middle)
                    Image(systemName: JournalIcon.forward).font(.caption)
                }
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
            }
            .buttonStyle(JournalActionStyle()).padding(.leading, -JournalStyle.Space.small)
            .accessibilityHint("更换供应商或模型")
            HStack(spacing: JournalStyle.Space.small) {
                Text("\(plan.requestCount) 次请求，API 按量计费。")
                    .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if configured {
                    Button("发送并整理") { send(plan) }
                        .buttonStyle(JournalButton()).fixedSize().accessibilityIdentifier("organize.send")
                } else {
                    Button("设置 API 密钥") { settingKey = true }.buttonStyle(JournalButton()).fixedSize()
                }
            }
        }
    }

    private func finishEditing() {
        typing = false
        editing = false
    }

    private func checkKey() {
        destination = InsightPreferences.load(in: book.insightDefaults)
        do { configured = try InsightKey.isConfigured(destination.provider) }
        catch { configured = false; show(error) }
    }

    private func send(_ plan: LongRecordPlan) {
        guard !busy, !reviewing, configured else { return }
        do { try book.checkInsightSources([entry]) }
        catch { show(error); return }
        issue = nil
        completed = 0
        request = Task { [destination] in
            do {
                let output = try await InsightKey.organize(plan, destination: destination) { done, _ in
                    await MainActor.run { if !Task.isCancelled { completed = done } }
                }
                guard !Task.isCancelled else { return }
                expanded = false
                result = output
            } catch {
                guard !Task.isCancelled else { return }
                show(error)
                checkKey()
            }
            request = nil
        }
    }

    private func show(_ error: Error) {
        issue = (error as? LocalizedError)?.errorDescription ?? "暂时无法整理，请稍后再试。"
    }

    private func save() {
        guard !saved, !blank else { return }
        do {
            try book.saveInsightCopy(result, sources: [entry])
            saved = true
            issue = nil
        } catch { show(error) }
    }

    private func cancel() {
        request?.cancel()
        request = nil
        issue = "已停止整理。已发出的请求仍可能产生费用。"
    }

    private func close() {
        if reviewing && !saved { discarding = true }
        else { request?.cancel(); dismiss() }
    }
}

struct AIOriginalButton: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: JournalStyle.Space.tight) {
                Text("查看全文")
                Image(systemName: JournalIcon.forward).font(JournalStyle.menuChevron).accessibilityHidden(true)
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle()).fixedSize()
    }
}

/// Keep the exact reviewed text selectable. Only the current request segment is
/// laid out, and neither the return action nor the segment controls scroll away.
struct AIOriginalReader: View {
    let day: String
    let count: Int
    let segments: [String]
    let back: () -> Void
    @State private var index = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: JournalStyle.Space.small) {
                Button(action: back) {
                    Label("收起原文", systemImage: JournalIcon.back)
                        .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                }
                .buttonStyle(JournalActionStyle()).fixedSize().padding(.leading, -JournalStyle.Space.small)
                Spacer(minLength: 0)
                Text(verbatim: day + "  ·  " + count.formatted() + " 字")
                    .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, JournalStyle.sheetInset).padding(.bottom, JournalStyle.Space.small)
            Divider()
            ScrollView {
                Text(verbatim: segments[index])
                    .font(.system(size: JournalStyle.editorSize)).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(JournalStyle.sheetInset)
                    .journalScrollContent()
            }
            .id(index).scrollBounceBehavior(.basedOnSize)
            if segments.count > 1 {
                Divider()
                HStack(spacing: JournalStyle.Space.small) {
                    ToolButton(icon: JournalIcon.back, label: "上一段") { index -= 1 }
                        .disabled(index == 0)
                    Menu {
                        Picker("跳至段落", selection: $index) {
                            ForEach(segments.indices, id: \.self) { page in
                                Text("第 \(page + 1) 段").tag(page)
                            }
                        }
                    } label: {
                        JournalMenuLabel(title: "第 \(index + 1) / \(segments.count) 段")
                            .monospacedDigit()
                    }
                    .quietMenu()
                    ToolButton(icon: JournalIcon.forward, label: "下一段") { index += 1 }
                        .disabled(index + 1 == segments.count)
                }
                .padding(.vertical, JournalStyle.Space.medium)
            }
        }
    }
}
