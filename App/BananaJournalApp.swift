import SwiftUI
import JournalCore
#if os(macOS)
import Sparkle
#endif

@main
struct BananaJournalApp: App {
    @State private var book = Notebook()
    @AppStorage("appearance") private var appearance = JournalAppearance.system
    #if os(macOS)
    @StateObject private var updates = JournalUpdates()
    private var canCheckForUpdates: Bool {
        updates.canCheck && !book.resettingWorkspace && !book.importing && !book.savingBatch
    }

    @AppStorage("writingSize") private var writingSize = JournalStyle.defaultWritingSize
    @AppStorage("showMenuExtra") private var showMenuExtra = true
    #endif
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        #if os(macOS)
        Window("蕉记", id: "journal") {
            content.frame(minWidth: 760, minHeight: 535)
                .environment(\.journalCheckForUpdates, canCheckForUpdates ? updates.check : nil)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1040, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { updates.check() }
                    .disabled(!canCheckForUpdates)
                Toggle("自动检查更新", isOn: Binding(
                    get: { updates.automatic }, set: { updates.setAutomatic($0) }
                ))
            }
            CommandGroup(after: .toolbar) {
                Button(book.writing ? "退出专注写作" : "专注写作") { book.toggleWriting() }
                    .keyboardShortcut("f", modifiers: [.command, .shift]).disabled(!book.canFocusWrite)
                if book.writing {
                    Button("放大字号") { writingSize = min(JournalStyle.writingSizes.upperBound, writingSize + 2) }
                        .keyboardShortcut("+").disabled(book.composingText)
                    Button("缩小字号") { writingSize = max(JournalStyle.writingSizes.lowerBound, writingSize - 2) }
                        .keyboardShortcut("-").disabled(book.composingText)
                    Button("恢复默认字号") { writingSize = JournalStyle.defaultWritingSize }
                        .keyboardShortcut("0").disabled(book.composingText)
                }
                Button(book.sidebarHidden ? "显示侧边栏" : "隐藏侧边栏") { book.sidebarHidden.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control]).disabled(book.writing)
            }
            CommandGroup(replacing: .newItem) {
                Button("新记录") { book.compose() }.keyboardShortcut("n")
                    .disabled(!book.canNavigate)
            }
            CommandGroup(after: .pasteboard) {
                Button("搜索记录") {
                    book.openPage(.journal)
                    book.sidebarHidden = false
                    book.showSearch = true
                }.keyboardShortcut("f")
                    .disabled(!book.canNavigate)
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { book.showSettings = true }.keyboardShortcut(",")
                    .disabled(!book.canNavigate)
            }
        }
        MenuBarExtra("快速记录", systemImage: JournalIcon.compose, isInserted: $showMenuExtra) {
            QuickCapturePanel(book: book, workspace: book.workspaceID)
                .id(book.workspaceID)
                .preferredColorScheme(appearance.scheme).tint(.leaf)
        }.menuBarExtraStyle(.window)
        #else
        WindowGroup { content }
        #endif
    }

    private var content: some View {
        JournalHome()
            .id(book.workspaceID)
            .environment(book).tint(.leaf)
            .preferredColorScheme(appearance.scheme)
            .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
            .task(id: phase) {
                guard phase == .active else { return }
                // The initializer already read every page on first launch.
                if book.activated && !book.readOnly && book.editing == nil && !book.importing &&
                    !book.syncing && !book.savingBatch {
                    guard book.refreshFiles() else { return }
                }
                book.activated = true
                while !Task.isCancelled {
                    book.today = CalendarDay.key(Date())
                    book.sync()
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
            .onChange(of: phase) {
                if phase != .active { book.flushDraft() }
                if phase == .background { book.sync() }
            }
            .onDisappear { book.flushDraft() }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                book.flushDraft()
            }
            #endif
    }
}

#if os(macOS)
/// Keep the controller alive for the lifetime of the app, including menu-bar-only use.
@MainActor
private final class JournalUpdates: ObservableObject {
    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false

    init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                  userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func check() { controller.updater.checkForUpdates() }

    func setAutomatic(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }
}
#endif
