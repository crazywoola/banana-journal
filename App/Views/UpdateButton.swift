import SwiftUI

#if os(macOS)
private enum JournalCheckForUpdates: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    var journalCheckForUpdates: (@MainActor () -> Void)? {
        get { self[JournalCheckForUpdates.self] }
        set { self[JournalCheckForUpdates.self] = newValue }
    }
}
#endif

struct UpdateButton: View {
    #if os(macOS)
    @Environment(\.journalCheckForUpdates) private var check
    #else
    @State private var checking = false
    @State private var message: String?
    @State private var available: SourceRelease?
    @Environment(\.openURL) private var openURL
    #endif

    var body: some View {
        control
            .buttonStyle(JournalActionStyle())
            .accessibilityIdentifier("settings.check-updates")
    }

    private func label(_ title: String, loading: Bool = false) -> some View {
        HStack(spacing: JournalStyle.Space.tight) {
            if loading {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                #if os(macOS)
                Image(systemName: JournalIcon.refresh).accessibilityHidden(true)
                #endif
            }
            Text(verbatim: title).lineLimit(1)
        }
        .font(JournalStyle.TypeStyle.label)
        .foregroundStyle(Color.leaf)
        .padding(.horizontal, JournalStyle.Space.small)
        .frame(minHeight: JournalStyle.tool)
        .contentShape(Rectangle())
    }

    private var control: some View {
        #if os(macOS)
        Button { check?() } label: { label("检查更新…") }
            .disabled(check == nil)
        #else
        Button { checking = true } label: { label(checking ? "检查中" : "检查更新", loading: checking) }
            .disabled(checking)
            .task(id: checking) {
                guard checking else { return }
                defer { checking = false }
                available = nil
                do {
                    let release = try await SourceRelease.latest()
                    guard !Task.isCancelled else { return }
                    guard let local = JournalVersion.number else {
                        message = "最新正式版为 \(release.number)。"
                        return
                    }
                    if release.isNewer(than: local) {
                        available = release
                        message = "发现新版本 \(release.number)。iPhone 版需要在 Mac 上用 Xcode 从源码更新。"
                    } else {
                        message = "当前没有可用更新。最新正式版为 \(release.number)。"
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    message = "暂时无法从 GitHub 获取版本信息，请检查网络后重试。"
                }
            }
            .alert("检查更新", isPresented: Binding(get: { message != nil },
                                                   set: { if !$0 { message = nil } })) {
                if let available {
                    Button("查看源码") { openURL(available.source) }
                }
                Button("关闭", role: .cancel) {}
            } message: { Text(message ?? "") }
        #endif
    }
}
