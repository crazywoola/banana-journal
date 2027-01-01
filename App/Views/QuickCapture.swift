#if os(macOS)
import SwiftUI
import JournalCore

struct QuickCapturePanel: View {
    let book: Notebook
    let workspace: UUID
    @Environment(\.openWindow) private var openWindow
    @State private var draft = QuickDraft()
    @State private var stored: QuickDraft?
    @State private var focused = true
    @State private var composing = false
    @State private var insertion: String?
    @State private var choosingMood = false
    @State private var posted: Bool?
    @State private var storageError: String?
    @State private var draftID = UUID()
    @State private var mediaPicker = MediaPickerState()

    private var attachments: MediaPicker {
        MediaPicker(state: mediaPicker, book: book, workspace: workspace, media: $draft.media,
                    draftID: { book.editing == nil ? draftID : nil }, didChange: persist)
    }

    private var blocked: String? {
        if book.resettingWorkspace || workspace != book.workspaceID { return "正在重置工作区" }
        if book.readOnly { return "日记当前只读" }
        if book.editing != nil { return "请先完成主窗口的编辑" }
        if book.importing { return "正在导入日记" }
        if book.mediaImports > 0 { return "正在添加附件" }
        if book.savingBatch { return "正在保存，请稍候" }
        return nil
    }

    private var canPost: Bool {
        blocked == nil && !composing &&
            (!draft.media.isEmpty || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
            HStack(spacing: JournalStyle.Space.small) {
                Image("BananaMark").resizable().scaledToFit().frame(width: 26, height: 26)
                Text("蕉记").font(.system(size: 15, weight: .semibold))
                Text(JournalDate.heading(Date())).font(.system(size: 13)).foregroundStyle(Color.quiet)
                Spacer()
                ToolButton(icon: JournalIcon.openWindow, label: "打开蕉记主窗口") {
                    openWindow(id: "journal")
                    NSApp.activate()
                }
            }
            ZStack(alignment: .topLeading) {
                if draft.text.isEmpty && !composing {
                    Text("记下这一刻…").font(.system(size: 16)).foregroundStyle(Color.hint)
                        .allowsHitTesting(false)
                }
                NativeJournalEditor(text: $draft.text, focused: $focused, isComposing: $composing,
                                    insertion: $insertion, onMedia: attachments.receive, onSubmit: post)
                    .accessibilityLabel("快速记录")
            }.frame(height: 100)
            if !draft.media.isEmpty {
                JournalMediaView(media: draft.media, onRemove: attachments.remove)
                    .environment(book).disabled(composing || blocked != nil)
            }
            HStack(spacing: JournalStyle.Space.tight) {
                Button { choosingMood.toggle() } label: {
                    if let mood = draft.mood {
                        Text(mood).font(.system(size: 20)).frame(width: JournalStyle.tool, height: JournalStyle.tool)
                    } else {
                        JournalMenuIcon(icon: JournalIcon.mood, size: 18, active: choosingMood)
                    }
                }
                .buttonStyle(JournalActionStyle(selected: choosingMood)).help("选择心情").accessibilityLabel("选择心情")
                .accessibilityValue(draft.mood.map(JournalMood.label) ?? "未选择")
                .disabled(composing)
                .popover(isPresented: $choosingMood, arrowEdge: .bottom) {
                    JournalMoodPicker(mood: $draft.mood) { choosingMood = false; focused = true }
                }
                attachments.button.disabled(composing || blocked != nil)
                ToolButton(icon: JournalIcon.tag, label: "添加标签") { insertion = "#" }.disabled(composing)
                TopicInsertButton(insertion: $insertion).disabled(composing)
                Spacer(minLength: 0)
                if let message = storageError ?? blocked {
                    Text(message).foregroundStyle(Color.quiet).lineLimit(2).minimumScaleFactor(0.85)
                } else if posted == false {
                    Text("记录失败，请重试").foregroundStyle(Color.quiet)
                } else if posted == true && draft.text.isEmpty && draft.media.isEmpty && !composing {
                    Label("已记录", systemImage: JournalIcon.success).foregroundStyle(Color.leaf)
                } else {
                    Text("⌘ ↩").foregroundStyle(Color.hint).accessibilityHidden(true)
                }
                Button("记录", action: post).buttonStyle(JournalButton())
                    .disabled(!canPost).help("⌘ ↩ 记录，回车换行").padding(.leading, JournalStyle.Space.tight)
            }
            .font(.system(size: 13))
            .padding(.leading, -JournalStyle.Space.tight)
        }
        .padding(JournalStyle.sheetInset).frame(width: 370)
        .foregroundStyle(Color.ink).background(Color.paper)
        .disabled(book.resettingWorkspace)
        .modifier(attachments)
        .onAppear {
            guard !book.resettingWorkspace, workspace == book.workspaceID else { return }
            focused = true
            posted = nil
            guard stored == nil, draft == QuickDraft() else { return }
            do {
                draft = try QuickDraft.read(from: book.quickDraftURL)
                book.quickDraftMedia = Set(draft.media)
                stored = draft
                storageError = nil
            } catch {
                // Preserve an unreadable draft. Direct posting can still succeed.
                storageError = "草稿不可用，请直接记录"
            }
        }
        .onChange(of: draft) { if draft != QuickDraft() { posted = nil } }
        .task(id: draft) {
            guard stored != draft else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            persist()
        }
        .onDisappear(perform: persist)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in persist() }
    }

    private func post() {
        guard canPost else { return }
        posted = book.quickPost(text: draft.text, mood: draft.mood, media: draft.media)
        guard posted == true else { return }
        draft = QuickDraft()
        draftID = UUID()
        insertion = nil
        focused = true
        persist()
    }

    private func persist() {
        // Disappearing menu extras can outlive the old window's workspace.
        guard workspace == book.workspaceID, !book.resettingWorkspace else { return }
        book.quickDraftMedia = Set(draft.media)
        guard let stored else { return }
        do {
            if stored != draft { try draft.write(to: book.quickDraftURL) }
            self.stored = draft
            storageError = nil
        } catch {
            storageError = posted == true ? "已记录，旧草稿未清除" : "草稿未能保存"
        }
    }
}

// A separate file keeps the menu bar independent of both kinds of main-window draft.
private struct QuickDraft: Codable, Equatable {
    var text = ""
    var mood: String?
    var media: [JournalMedia] = []

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        mood = try values.decodeIfPresent(String.self, forKey: .mood)
        media = try values.decodeIfPresent([JournalMedia].self, forKey: .media) ?? []
    }

    static func read(from file: URL) throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
    }

    func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
#endif
