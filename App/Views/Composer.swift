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

/// Share the native selection-aware command across all capture surfaces.
struct TopicInsertButton: View {
    @Binding var insertion: String?
    var compact = false

    var body: some View {
        Button { insertion = "[[" } label: {
            HStack(spacing: 2) {
                if !compact { Text("[[") }
                Text("话题")
                if !compact { Text("]]") }
            }
            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf).fixedSize()
            .padding(.horizontal, compact ? 2 : JournalStyle.Space.tight)
            .frame(minWidth: JournalStyle.tool, minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle())
        .accessibilityLabel("插入话题")
        .accessibilityHint("选中文字可转成话题，输入话题后再点一次继续写正文")
        .accessibilityIdentifier("editor.topic")
        .help("插入话题  ⌘K\n选中文字可直接转为话题")
    }
}

struct Composer: View {
    @Environment(Notebook.self) private var book
    @Binding var text: String
    @Binding var mood: String?
    @Binding var media: [JournalMedia]
    @Binding var focused: Bool
    var editing = false
    var cancel: (() -> Void)?
    var submit: () -> Void

    @State private var composing = false
    @State private var insertion: String?
    @State private var preview = false
    @State private var pickingReference = false
    @State private var reference: JournalReference?
    @State private var pendingReference: UUID?
    @Environment(\.writingHeight) private var viewport
    @AppStorage("writingSize") private var writingSize = JournalStyle.defaultWritingSize
    @AppStorage("writingSerif") private var serif = true
    private var writing: Bool { book.writing && (book.editing != nil) == editing }
    @State private var formatting = false
    @State private var showingMoods = false
    @State private var height: CGFloat = 88
    @State private var mediaPicker = MediaPickerState()

    private var attachments: MediaPicker {
        MediaPicker(state: mediaPicker, book: book, workspace: book.workspaceID, media: $media, draftID: {
            editing ? book.editing : (book.editing == nil ? book.draft.id : nil)
        })
    }

    private var empty: Bool { media.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var enabled: Bool { !empty && !composing && !book.readOnly && book.mediaImports == 0 }
    // Align the outer glyphs with the text while retaining their full hit targets.
    private var toolInset: CGFloat { (JournalStyle.tool - 20) / 2 }
    private var selectedDay: String { book.feed.day ?? book.today }
    private var otherDraftDay: String? {
        guard !editing, let day = book.draft.day, day != selectedDay else { return nil }
        return day
    }
    private var inputHeight: CGFloat {
        if preview && !media.isEmpty { return 256 }
        return max(editing ? 125 : 88, min(height + 14, editing ? 245 : 180))
    }

    private var writingHeight: CGFloat {
        // Leave room for typing with the keyboard up on a small phone.
        let thumbnails: CGFloat = !preview && !media.isEmpty ? 80 + JournalStyle.Space.medium : 0
        let dateHeight = otherDraftDay == nil ? 0 : JournalStyle.tool + JournalStyle.Space.medium
        return max(viewport, 228 + dateHeight + thumbnails + (formatting && !preview ? 56 : 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            if writing { writingBar }
            if let day = otherDraftDay { draftDate(day) }
            if formatting && !preview { formatBar }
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
                                    onOpenTopic: openTopic, onOpenReference: openReference,
                                    onMedia: attachments.receive) { if enabled { submit() } }
                    .accessibilityLabel(editing ? "编辑记录" : "写下想法")
                    .opacity(preview ? 0 : 1).allowsHitTesting(!preview).accessibilityHidden(preview)
                if preview {
                    ScrollView {
                        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                            if !text.isEmpty {
                                MarkdownBody(text: text, onTopic: openTopic, onReference: openReference, onToggleTask: { line in
                                    text = MarkdownPreview.togglingTask(in: text, line: line)
                                })
                            }
                            if !media.isEmpty { JournalMediaView(media: media) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }.frame(height: writing ? nil : inputHeight)
                .frame(maxHeight: writing ? .infinity : nil)
                .padding(.trailing, showFocusButton && !preview ? JournalStyle.tool - toolInset + JournalStyle.Space.small : 0)
                .overlay(alignment: .topTrailing) {
                    if showFocusButton && !preview { focusButton.offset(x: toolInset, y: -toolInset) }
                }
            if !preview && !media.isEmpty {
                JournalMediaView(media: media, onRemove: attachments.remove)
                    .disabled(composing || book.mediaImports > 0)
            }
            Rectangle().fill(Color.hairline.opacity(0.8)).frame(height: 1)
                .accessibilityHidden(true)
            HStack(spacing: 2) {
                Button { showingMoods.toggle() } label: {
                    Group {
                        if let mood { Text(mood).font(.system(size: 21)).accessibilityLabel(JournalMood.label(mood)) }
                        else { Image(systemName: JournalIcon.mood).font(.system(size: 18)).foregroundStyle(Color.quiet) }
                    }.frame(width: JournalStyle.tool, height: JournalStyle.tool).contentShape(Rectangle())
                }
                .buttonStyle(JournalActionStyle(selected: showingMoods)).help("选择心情").accessibilityLabel("选择心情")
                .popover(isPresented: $showingMoods, arrowEdge: .bottom) {
                    JournalMoodPicker(mood: $mood) { showingMoods = false }
                }
                ViewThatFits(in: .horizontal) {
                    editingTools(.full)
                    editingTools(.compact)
                    editingTools(.narrow)
                    editingTools(.minimal)
                }
                Spacer(minLength: 1)
                if let cancel, !writing {
                    Button(action: cancel) {
                        Text("取消").font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle()).fixedSize().padding(.trailing, JournalStyle.Space.tight)
                        .disabled(book.mediaImports > 0)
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
                .buttonStyle(CaptureButtonStyle(enabled: enabled)).fixedSize()
                .disabled(!enabled)
                .accessibilityIdentifier(editing ? "save-edit" : "save-entry")
                .help("⌘ ↩ 保存，回车换行")
            }.padding(.leading, -toolInset)
        }
        .padding(.horizontal, writing ? 4 : JournalStyle.Space.regular)
        #if os(macOS)
        .padding(.top, writing ? 40 : 21).padding(.bottom, writing ? 28 : 14)
        #else
        .padding(.top, writing ? 6 : 19).padding(.bottom, writing ? 9 : 14)
        #endif
        .frame(height: writing ? writingHeight : nil)
        .background {
            if !writing {
                Color.clear.paperSurface(focused: focused, radius: JournalStyle.Radius.editor)
            }
        }
        .shadow(color: writing ? .clear : Color.softShadow, radius: 11, y: 4)
        .modifier(attachments)
        .sheet(item: $reference) { EntryReferenceReader(reference: $0) }
        .sheet(isPresented: $pickingReference, onDismiss: insertReference) {
            EntryReferencePicker { pendingReference = $0.id }
        }
        .onChange(of: focused) { if focused { preview = false } }
        .onChange(of: composing) { book.composingText = composing }
        .onChange(of: writing) {
            if writing { preview = false; focused = true }
        }
        .onDisappear { if composing { book.composingText = false } }
    }

    private func openReference(_ id: UUID) { reference = JournalReference(id) }

    private var showFocusButton: Bool { !writing && book.activePage == .journal }

    private var focusButton: some View {
        ToolButton(icon: JournalIcon.focus, label: "专注写作", size: 17) {
            book.toggleWriting()
            focused = true
        }.disabled(composing || book.mediaImports > 0)
    }

    private func draftDate(_ day: String) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Text("将记入 \(day)").foregroundStyle(Color.quiet)
            Button {
                book.draft.day = selectedDay
            } label: {
                Text(selectedDay == book.today ? "改为今天" : "改为 \(selectedDay)")
                    .foregroundStyle(Color.leaf).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
            }
            .buttonStyle(JournalActionStyle())
            .disabled(composing).accessibilityIdentifier("draft.change-day")
        }
        .font(JournalStyle.TypeStyle.label).monospacedDigit().frame(minHeight: JournalStyle.tool)
    }

    private func insertReference() {
        guard let id = pendingReference else { return }
        pendingReference = nil
        guard let entry = book.referenceTarget(id) else { book.message = "原记录不可用"; return }
        // Return focus to the same native editor only after the picker closes.
        insertion = JournalReference.markdown(for: entry)
    }

    private enum ToolbarLayout { case full, compact, narrow, minimal }

    private func editingTools(_ layout: ToolbarLayout) -> some View {
        let compact = layout != .full
        let narrow = layout == .narrow || layout == .minimal
        #if os(iOS)
        let showKeyboard = focused && !writing && !preview
        #else
        let showKeyboard = false
        #endif
        let previewInMenu = !preview && (layout == .minimal || (compact && showKeyboard))
        return HStack(spacing: 2) {
            if !preview {
                if layout != .minimal { attachments.button.disabled(composing) }
                if !compact {
                    ToolButton(icon: JournalIcon.tag, label: "添加标签") { insertion = "#" }.disabled(composing)
                }
                TopicInsertButton(insertion: $insertion, compact: layout == .minimal)
                    .disabled(composing)
                if !narrow {
                    ToolButton(icon: JournalIcon.reference, label: "引用日记") {
                        pickingReference = true
                    }.disabled(composing)
                }
                if compact {
                    Menu {
                        Button("添加标签", systemImage: JournalIcon.tag) { insertion = "#" }
                        if layout == .minimal { attachments.sources }
                        if narrow {
                            Button("引用日记", systemImage: JournalIcon.reference) { pickingReference = true }
                        }
                        if previewInMenu {
                            Button("预览 Markdown", systemImage: JournalIcon.preview) {
                                preview = true
                                focused = false
                            }.disabled(empty)
                        }
                        Button("Markdown 样式", systemImage: JournalIcon.format) { formatting.toggle() }
                    } label: { JournalMenuIcon(icon: JournalIcon.more, active: formatting) }
                    .quietMenu(selected: formatting).accessibilityLabel("更多编辑工具").disabled(composing)
                } else {
                    ToolButton(icon: JournalIcon.format, label: "Markdown 样式", active: formatting) {
                        formatting.toggle()
                    }
                }
            }
            if !previewInMenu {
                ToolButton(icon: preview ? JournalIcon.edit : JournalIcon.preview, label: preview ? "继续编辑" : "预览 Markdown",
                           active: preview) {
                    preview.toggle()
                    focused = !preview
                }.disabled(composing || (empty && !preview))
            }
            if preview && showFocusButton { focusButton }
            if showKeyboard {
                ToolButton(icon: JournalIcon.keyboard, label: "收起键盘") { focused = false }.disabled(composing)
            }
        }.fixedSize()
    }

    private func openTopic(_ name: String) {
        if book.editing == nil && writing { book.toggleWriting() }
        book.select(.topic(name), retainingSource: true)
    }

    private var writingBar: some View {
        HStack(spacing: 6) {
            Button { book.toggleWriting() } label: {
                Label("返回", systemImage: JournalIcon.back)
                    .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.leaf)
                    .padding(.horizontal, JournalStyle.Space.tight)
                    .frame(minHeight: JournalStyle.actionHeight).contentShape(Rectangle())
            }.buttonStyle(JournalActionStyle()).accessibilityLabel("退出专注写作").help("退出专注写作")
                .disabled(composing || book.mediaImports > 0)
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
                JournalMenuLabel(title: "字体")
            }.quietMenu().accessibilityLabel("写作字体").help("写作字体").disabled(composing)
            #if os(iOS)
            if focused {
                ToolButton(icon: JournalIcon.keyboard, label: "收起键盘") { focused = false }.disabled(composing)
            }
            #endif
        }.foregroundStyle(Color.quiet).padding(.bottom, JournalStyle.Space.small)
    }

    private var formatBar: some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    format(JournalIcon.bold, "加粗", "**")
                    format(JournalIcon.italic, "斜体", "*")
                    format(JournalIcon.strike, "删除线", "~~")
                    format(JournalIcon.code, "代码", "\u{60}")
                    format(JournalIcon.heading, "标题", "# ")
                    format(JournalIcon.quote, "引用", "> ")
                    format(JournalIcon.list, "列表", "- ")
                    format(JournalIcon.tasks, "待办", "- [ ] ")
                }
            }.frame(height: JournalStyle.tool).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            Divider()
        }.disabled(composing)
    }

    private func format(_ icon: String, _ label: String, _ value: String) -> some View {
        ToolButton(icon: icon, label: label, size: 14) { insertion = value }
    }
}

private struct CaptureButtonStyle: ButtonStyle {
    let enabled: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let emphasis: Double = configuration.isPressed ? 0.14 : (enabled && hovering ? 0.07 : 0)
        configuration.label
            .font(JournalStyle.TypeStyle.action)
            .foregroundStyle(Color.onHoney)
            .padding(.horizontal, 14).frame(height: JournalStyle.actionHeight)
            .background {
                Capsule().fill(Color.honey.opacity(enabled ? 1 : 0.72))
                    .overlay { Capsule().fill(Color.onHoney.opacity(emphasis)) }
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: emphasis)
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}
