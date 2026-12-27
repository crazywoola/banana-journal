import SwiftUI
import JournalCore

struct KeyPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var key = ""
    @State private var configured = false
    @State private var failure: String?
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label("关联洞察", systemImage: JournalIcon.insights).font(.title2.bold())
                Spacer()
                ToolButton(icon: JournalIcon.close, label: "关闭") { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Text("OpenAI API Key").fontWeight(.medium)
                        Spacer()
                        if configured {
                            Label("已保存在本机", systemImage: JournalIcon.protected).font(.caption).foregroundStyle(Color.leaf)
                        }
                    }
                    SecureField(configured ? "输入新密钥以替换" : "粘贴你的密钥", text: $key)
                        .accessibilityLabel("OpenAI API Key")
                        .privacySensitive()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.asciiCapable)
                        #endif
                        .textFieldStyle(.plain).padding(14)
                        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
                        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.button).stroke(Color.hairline))
                    Text("密钥由本机钥匙串加密保存，两台设备需各自设置。仅在你点发送时，才会把选中的正文和日期交给 OpenAI。")
                    Text("模型  " + JournalInsights.model + "  ·  按 API 用量计费")
                    Link("查看 OpenAI 数据保留说明 ↗", destination: URL(string: "https://developers.openai.com/api/docs/guides/your-data")!)
                        .foregroundStyle(Color.leaf)
                    if let failure { Text(failure).foregroundStyle(.orange) }
                }.font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(4)
            }
            HStack {
                if configured {
                    Button("移除密钥", role: .destructive) { removing = true }.buttonStyle(.plain).foregroundStyle(.red)
                }
                Spacer()
                Button("保存密钥") {
                    do {
                        try InsightKey.save(key)
                        key = ""
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.buttonStyle(JournalButton()).disabled(key.isEmpty)
            }
        }
        .padding(JournalStyle.Space.large).sheetSize(460, 374)
        .background(Color.canvas).foregroundStyle(Color.ink)
        .onAppear {
            do { configured = try InsightKey.isConfigured() }
            catch { failure = error.localizedDescription }
        }
        .onDisappear { key = "" }
        .onChange(of: phase) { if phase == .background { key = "" } }
        .confirmationDialog("移除本机密钥？", isPresented: $removing, titleVisibility: .visible) {
            Button("移除密钥", role: .destructive) {
                do { try InsightKey.remove(); key = ""; dismiss() }
                catch { failure = error.localizedDescription }
            }
        } message: { Text("已保存的记录会保留。此操作不会撤销 OpenAI 账户中的密钥。") }
    }
}
