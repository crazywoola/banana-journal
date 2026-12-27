import SwiftUI
import JournalCore

private enum WritingHeight: EnvironmentKey {
    static let defaultValue: CGFloat = 600
}

extension EnvironmentValues {
    var writingHeight: CGFloat {
        get { self[WritingHeight.self] }
        set { self[WritingHeight.self] = newValue }
    }
}

struct Composer: View {
    @Environment(Notebook.self) private var book
    @Binding var text: String
    @Binding var mood: String?
    @Binding var focused: Bool
    var editing = false
    var cancel: (() -> Void)?
    var submit: () -> Void

    @State private var composing = false
    @State private var insertion: String?
    @State private var preview = false
    @Environment(\.writingHeight) private var viewport
    @AppStorage("writingSize") private var writingSize = JournalStyle.defaultWritingSize
    @AppStorage("writingSerif") private var serif = true
    private var writing: Bool { book.writing && (book.editing != nil) == editing }
    @State private var formatting = false
    @State private var showingMoods = false
    @State private var height: CGFloat = 88

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var enabled: Bool { !empty && !composing && !book.readOnly }
    private var inputHeight: CGFloat {
        return max(editing ? 125 : 88, min(height + 14, editing ? 245 : 180))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            if writing { writingBar }
            if formatting { formatBar }
            ZStack(alignment: .topLeading) {
                Text(verbatim: String(text.prefix(1200))).font(.system(size: 17)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.size.height, initial: true) { _, value in height = value }
                    }).hidden().accessibilityHidden(true)
                    .frame(height: 1, alignment: .top)
                if text.isEmpty && !composing && !preview {
                    Text("写下此刻的想法…")
                        .font(.system(size: writing ? CGFloat(writingSize) : JournalStyle.editorSize))
                        .foregroundStyle(Color.hint).allowsHitTesting(false)
                }
                NativeJournalEditor(text: $text, focused: $focused, isComposing: $composing,
                                    insertion: $insertion, fontSize: writing ? CGFloat(writingSize) : nil,
                                    fontDesign: writing && serif ? .serif : .default,
                                    onOpenTopic: openTopic) { if enabled { submit() } }
                    .accessibilityLabel(editing ? "编辑记录" : "写下想法")
                    .opacity(preview ? 0 : 1).allowsHitTesting(!preview).accessibilityHidden(preview)
                if preview {
                    ScrollView {
                        MarkdownBody(text: text, onTopic: openTopic, onToggleTask: { line in
                            text = MarkdownPreview.togglingTask(in: text, line: line)
                        }).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(height: writing ? nil : inputHeight)
                .frame(maxHeight: writing ? .infinity : nil)
                .padding(.trailing, !writing && !preview ? 33 : 0)
                .overlay(alignment: .topTrailing) {
                    if !writing {
                        ToolButton(icon: JournalIcon.focus, label: "专注写作", size: 17) {
                            book.toggleWriting()
                            focused = true
                        }.disabled(composing).offset(x: 5, y: -6)
                    }
                }
            if writing { Divider() }
            HStack(spacing: 2) {
                Button { showingMoods.toggle() } label: {
                    Group {
                        if let mood { Text(mood).font(.system(size: 21)).accessibilityLabel(JournalMood.label(mood)) }
                        else { Image(systemName: JournalIcon.mood).font(.system(size: 18)).foregroundStyle(Color.quiet) }
                    }.frame(width: JournalStyle.tool, height: JournalStyle.tool).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("选择心情").accessibilityLabel("选择心情")
                .popover(isPresented: $showingMoods, arrowEdge: .bottom) { moodPicker }
                if !preview {
                    ToolButton(icon: JournalIcon.tag, label: "添加标签") { insertion = "#" }.disabled(composing)
                    ToolButton(icon: JournalIcon.link, label: "插入双链 [[主题]]") { insertion = "[[" }.disabled(composing)
                    ToolButton(icon: JournalIcon.format, label: "Markdown 样式", active: formatting) {
                        formatting.toggle()
                    }
                }
                ToolButton(icon: preview ? JournalIcon.edit : JournalIcon.preview, label: preview ? "继续编辑" : "预览 Markdown",
                           active: preview) {
                    preview.toggle()
                    focused = !preview
                }.disabled(composing || (empty && !preview))
                #if os(iOS)
                if focused && !editing && !writing {
                    ToolButton(icon: JournalIcon.keyboard, label: "收起键盘") { focused = false }
                }
                #endif
                Spacer(minLength: 1)
                if let cancel, !writing {
                    Button("取消", action: cancel).buttonStyle(.plain).foregroundStyle(Color.quiet)
                        .font(JournalStyle.TypeStyle.body).padding(.trailing, 6)
                }
                Button {
                    preview = false
                    submit()
                } label: {
                    HStack(spacing: 7) {
                        Text(editing ? "保存" : "记录")
                        if !editing { Image(systemName: JournalIcon.up).font(.system(size: 13, weight: .bold)) }
                    }.fixedSize()
                }
                .buttonStyle(CaptureButtonStyle(enabled: enabled))
                .disabled(!enabled)
                .accessibilityIdentifier(editing ? "save-edit" : "save-entry")
                .help("⌘ ↩ 保存，回车换行")
            }.padding(.leading, -5)
        }
        .padding(.horizontal, writing ? 4 : JournalStyle.Space.regular)
        #if os(macOS)
        .padding(.top, writing ? 40 : 21).padding(.bottom, writing ? 28 : 14)
        #else
        .padding(.top, writing ? 6 : 19).padding(.bottom, writing ? 9 : 14)
        #endif
        .frame(height: writing ? max(228, viewport) : nil)
        .background(writing ? Color.clear : Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.editor))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.editor)
            .stroke(writing ? Color.clear : (focused ? Color.leaf.opacity(0.43) : Color.hairline), lineWidth: 1))
        .shadow(color: writing ? .clear : Color.softShadow, radius: 11, y: 4)
        .onChange(of: focused) { if focused { preview = false } }
        .onChange(of: composing) { book.composingText = composing }
        .onChange(of: writing) {
            if writing { preview = false; focused = true }
        }
        .onDisappear { if composing { book.composingText = false } }
    }

    private func openTopic(_ name: String) {
        if book.editing == nil && writing { book.toggleWriting() }
        book.select(.topic(name))
    }

    private var writingBar: some View {
        HStack(spacing: 6) {
            Button { book.toggleWriting() } label: {
                Label("返回", systemImage: JournalIcon.back)
                    .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.leaf)
                    .frame(minHeight: JournalStyle.actionHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("退出专注写作").help("退出专注写作").disabled(composing)
            Spacer(minLength: 2)
            Text("\(text.count) 字").monospacedDigit().font(JournalStyle.TypeStyle.label)
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                ToolButton(icon: JournalIcon.smaller, label: "缩小字号", size: 14) {
                    writingSize = max(JournalStyle.writingSizes.lowerBound, writingSize - 2)
                }.disabled(composing || writingSize <= JournalStyle.writingSizes.lowerBound)
                Text("\(writingSize)").font(JournalStyle.TypeStyle.label).monospacedDigit()
                    .frame(minWidth: 22).accessibilityLabel("字号 \(writingSize) 点")
                ToolButton(icon: JournalIcon.larger, label: "放大字号", size: 14) {
                    writingSize = min(JournalStyle.writingSizes.upperBound, writingSize + 2)
                }.disabled(composing || writingSize >= JournalStyle.writingSizes.upperBound)
            }.background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
            Menu {
                Button("系统字体") { serif = false }
                Button("衬线字体") { serif = true }
                Button("恢复默认字号") { writingSize = JournalStyle.defaultWritingSize }
            } label: {
                Text("字体").font(.system(size: 14, weight: .medium, design: serif ? .serif : .default))
                    .frame(width: JournalStyle.tool, height: JournalStyle.tool)
            }.quietMenu().accessibilityLabel("写作字体").help("写作字体").disabled(composing)
            #if os(iOS)
            if focused {
                ToolButton(icon: JournalIcon.keyboard, label: "收起键盘") { focused = false }
            }
            #endif
        }.foregroundStyle(Color.quiet).padding(.bottom, JournalStyle.Space.small)
    }

    private var formatBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 1) {
                format(JournalIcon.bold, "加粗", "**")
                format(JournalIcon.italic, "斜体", "*")
                format(JournalIcon.strike, "删除线", "~~")
                format(JournalIcon.code, "代码", "\u{60}")
                format(JournalIcon.heading, "标题", "# ")
                format(JournalIcon.quote, "引用", "> ")
                format(JournalIcon.list, "列表", "- ")
                format(JournalIcon.tasks, "待办", "- [ ] ")
                Spacer(minLength: 0)
            }
            Divider()
        }.disabled(composing || preview)
    }

    private func format(_ icon: String, _ label: String, _ value: String) -> some View {
        ToolButton(icon: icon, label: label, size: 14) { insertion = value }
    }

    private var moodPicker: some View {
        VStack(spacing: 10) {
            HStack(spacing: JournalStyle.Space.tight) {
                ForEach(JournalMood.all, id: \.emoji) { item in
                    Button { mood = item.emoji; showingMoods = false } label: {
                        VStack(spacing: 6) {
                            Text(item.emoji).font(.system(size: 24))
                            Text(item.name).font(.system(size: 11)).foregroundStyle(Color.quiet)
                        }.frame(width: 40, height: 58).background(mood == item.emoji ? Color.selection : .clear,
                                               in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                    }.buttonStyle(.plain).accessibilityLabel(item.name)
                        .accessibilityAddTraits(mood == item.emoji ? .isSelected : [])
                }
            }
            if mood != nil {
                Button("清除心情") { mood = nil; showingMoods = false }.buttonStyle(.plain)
            }
        }.padding(14).presentationCompactAdaptation(.popover)
    }
}

private struct CaptureButtonStyle: ButtonStyle {
    let enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JournalStyle.TypeStyle.action)
            .foregroundStyle(Color.onHoney)
            .padding(.horizontal, 14).frame(height: JournalStyle.actionHeight)
            .background(Color.honey.opacity(enabled ? 1 : 0.72), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}
