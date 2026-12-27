#if os(macOS)
import SwiftUI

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

    private var blocked: String? {
        if book.resettingWorkspace || workspace != book.workspaceID { return "正在重置工作区" }
        if book.readOnly { return "日记当前只读" }
        if book.editing != nil { return "请先完成主窗口的编辑" }
        if book.importing { return "正在导入日记" }
        if book.savingBatch { return "正在保存，请稍候" }
        return nil
    }

    private var canPost: Bool {
        blocked == nil && !composing && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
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
                                    insertion: $insertion, onSubmit: post)
                    .accessibilityLabel("快速记录")
            }.frame(height: 100)
            HStack(spacing: JournalStyle.Space.tight) {
                Button { choosingMood.toggle() } label: {
                    if let mood = draft.mood {
                        Text(mood).font(.system(size: 20)).frame(width: JournalStyle.tool, height: JournalStyle.tool)
                    } else {
                        JournalMenuIcon(icon: JournalIcon.mood, size: 18, active: choosingMood)
                    }
                }
                .buttonStyle(.plain).journalHover().help("选择心情").accessibilityLabel("选择心情")
                .accessibilityValue(draft.mood.map(JournalMood.label) ?? "未选择")
                .disabled(composing)
                .popover(isPresented: $choosingMood, arrowEdge: .bottom) {
                    JournalMoodPicker(mood: $draft.mood) { choosingMood = false; focused = true }
                }
                ToolButton(icon: JournalIcon.tag, label: "添加标签") { insertion = "#" }.disabled(composing)
                Spacer(minLength: 0)
                if let message = storageError ?? blocked {
                    Text(message).foregroundStyle(Color.quiet)
                } else if posted == false {
                    Text("记录失败，请重试").foregroundStyle(Color.quiet)
                } else if posted == true && draft.text.isEmpty && !composing {
                    Label("已记录", systemImage: JournalIcon.success).foregroundStyle(Color.leaf)
                } else {
                    Text("⌘ ↩").foregroundStyle(Color.hint).accessibilityHidden(true)
                }
                Button("记录", action: post).buttonStyle(JournalButton())
                    .disabled(!canPost).help("⌘ ↩ 记录，回车换行").padding(.leading, 6)
            }
            .font(.system(size: 13))
            .padding(.leading, -5)
        }
        .padding(18).frame(width: 370)
        .foregroundStyle(Color.ink).background(Color.paper)
        .disabled(book.resettingWorkspace)
        .onAppear {
            guard !book.resettingWorkspace, workspace == book.workspaceID else { return }
            focused = true
            posted = nil
            guard stored == nil, draft == QuickDraft() else { return }
            do {
                draft = try QuickDraft.read()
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
        posted = book.quickPost(text: draft.text, mood: draft.mood)
        guard posted == true else { return }
        draft = QuickDraft()
        insertion = nil
        focused = true
        persist()
    }

    private func persist() {
        // Disappearing menu extras can outlive the old window's workspace.
        guard workspace == book.workspaceID, !book.resettingWorkspace, let stored else { return }
        do {
            if stored != draft { try draft.write() }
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
    static let file = URL.applicationSupportDirectory.appending(path: "BananaJournal/QuickDraft.json")

    static func read() throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
    }

    func write() throws {
        try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }
}
#endif
