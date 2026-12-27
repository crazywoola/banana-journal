import SwiftUI
import JournalCore

struct KeyPanel: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var provider = InsightProvider.openAI
    @State private var key = ""
    @State private var configured = false
    @State private var model = ""
    @State private var manual = false
    @State private var catalog: [String]?
    @State private var request: Task<Void, Never>?
    @State private var failure: String?
    @State private var removing = false
    @FocusState private var editingModel: Bool

    private var destination: InsightPreferences {
        InsightPreferences(provider: provider, model: model)
    }

    private var modelChoices: [String] { catalog ?? provider.presets }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
            JournalSheetHeader(title: "关联洞察") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    Picker("供应商", selection: Binding(get: { provider }, set: select)) {
                        ForEach(InsightProvider.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    credential
                    Divider()
                    modelSelection
                    privacy
                }
                .font(JournalStyle.TypeStyle.body)
                .foregroundStyle(Color.quiet)
                .lineSpacing(3)
                .journalScrollContent()
            }
            .scrollDismissesKeyboard(.interactively)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if configured {
                    Button("移除密钥", role: .destructive) { removing = true }
                        .buttonStyle(.plain).foregroundStyle(.red).disabled(request != nil)
                }
                Spacer()
                Button(key.isEmpty ? "保存设置" : "保存密钥", action: save)
                    .buttonStyle(JournalButton())
                    .disabled(request != nil || destination.model.isEmpty)
            }
        }
        .padding(JournalStyle.Space.large).sheetSize(462, 524)
        .foregroundStyle(Color.ink).tint(Color.leaf)
        .onAppear { select(InsightPreferences.load(in: book.insightDefaults).provider) }
        .onDisappear(perform: clearInput)
        .onChange(of: phase) { if phase == .background { clearInput() } }
        .confirmationDialog("移除本机的 \(provider.rawValue) 密钥？", isPresented: $removing, titleVisibility: .visible) {
            Button("移除密钥", role: .destructive) {
                do { try InsightKey.remove(provider); clearInput(); dismiss() }
                catch { failure = error.localizedDescription }
            }
        } message: {
            Text("保留日记和其他供应商的配置。要撤销密钥，请前往 \(provider.rawValue) 账户。")
        }
    }

    private var credential: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack {
                Text(provider.rawValue + " API Key").fontWeight(.medium).foregroundStyle(Color.ink)
                Spacer()
                if configured {
                    Label("已保存在本机", systemImage: JournalIcon.protected)
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.leaf)
                }
            }
            SecureField(configured ? "输入新密钥以替换" : "粘贴你的密钥", text: $key)
                .id(provider)
                .accessibilityLabel(provider.rawValue + " API Key")
                .privacySensitive().autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .textFieldStyle(.plain).padding(JournalStyle.Space.medium)
                .foregroundStyle(Color.ink)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
                .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.row).strokeBorder(Color.hairline).allowsHitTesting(false))
                .disabled(request != nil)
                .onChange(of: key) { catalog = nil; failure = nil }
            Text("各供应商的密钥分别保存在本机钥匙串，其他设备需单独设置。")
                .font(JournalStyle.TypeStyle.caption)
        }
    }

    private var modelSelection: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack {
                Text("文本模型").fontWeight(.medium).foregroundStyle(Color.ink)
                Spacer()
                if request != nil {
                    ProgressView().controlSize(.small)
                    Button("取消", action: cancel).buttonStyle(.plain).foregroundStyle(Color.leaf)
                } else {
                    Button(action: fetch) {
                        Label(catalog == nil ? "获取模型" : "刷新模型", systemImage: JournalIcon.refresh)
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.leaf)
                    .disabled(!configured && key.isEmpty)
                }
            }
            Menu {
                Picker("文本模型", selection: Binding(get: { manual ? "" : model }, set: chooseModel)) {
                    if !manual && !modelChoices.contains(model) {
                        Text(verbatim: model + " · 当前").tag(model)
                    }
                    ForEach(modelChoices, id: \.self) { id in Text(verbatim: id).tag(id) }
                    Text("手动输入…").tag("")
                }.pickerStyle(.inline)
            } label: {
                JournalMenuLabel(title: manual ? "手动输入…" : model, fillsWidth: true)
                    .padding(.horizontal, JournalStyle.Space.tight)
                    .frame(maxWidth: .infinity, minHeight: JournalStyle.actionHeight)
                    .contentShape(Rectangle())
            }
            .quietMenu()
            .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
            .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.row).strokeBorder(Color.hairline).allowsHitTesting(false))
            .accessibilityLabel(manual ? "手动输入…" : model)
            .accessibilityIdentifier("insight.models")
            if manual {
                TextField("模型 ID，例如 " + provider.defaultModel, text: $model)
                    .accessibilityIdentifier("insight.customModel")
                    .focused($editingModel)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                    .textFieldStyle(.plain).padding(JournalStyle.Space.medium)
                    .foregroundStyle(Color.ink)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
                    .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.row).strokeBorder(Color.hairline).allowsHitTesting(false))
                    .onChange(of: model) { failure = nil }
            }
            if let catalog {
                Text(catalog.contains(destination.model) ? "获取到 \(catalog.count) 个文本模型候选。"
                     : "当前模型不在返回的列表中，请核对模型 ID 或重新选择。")
                    .font(JournalStyle.TypeStyle.caption)
            } else {
                Text("获取列表仅使用 \(provider.rawValue) 密钥，不会发送日记。也可直接选择预设或手动输入。")
                    .font(JournalStyle.TypeStyle.caption)
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            Text("点发送后，所选记录的日期和正文会提交给 \(provider.rawValue)，按 API 用量计费。")
            switch provider {
            case .openAI:
                Link("OpenAI 数据保留说明 ↗", destination: URL(string: "https://developers.openai.com/api/docs/guides/your-data")!)
                    .foregroundStyle(Color.leaf)
            case .deepSeek:
                Link("DeepSeek API 说明 ↗", destination: URL(string: "https://api-docs.deepseek.com/zh-cn/")!)
                    .foregroundStyle(Color.leaf)
            }
        }.font(JournalStyle.TypeStyle.caption)
    }

    private func select(_ next: InsightProvider) {
        clearInput()
        provider = next
        editingModel = false
        model = InsightPreferences.load(in: book.insightDefaults, for: next).model
        manual = !next.presets.contains(model)
        configured = false
        failure = nil
        do { configured = try InsightKey.isConfigured(next) }
        catch { failure = error.localizedDescription }
    }

    private func chooseModel(_ value: String) {
        manual = value.isEmpty
        model = value
        failure = nil
        editingModel = manual
    }

    private func cancel() {
        request?.cancel()
        request = nil
    }

    private func clearInput() {
        cancel()
        key = ""
        catalog = nil
    }

    private func fetch() {
        guard request == nil, configured || !key.isEmpty else { return }
        failure = nil
        request = Task { [provider, key] in
            do {
                let models = try await InsightKey.models(for: provider, using: key)
                guard !Task.isCancelled else { return }
                catalog = models
                if models.contains(model) { manual = false }
            } catch {
                guard !Task.isCancelled else { return }
                if let problem = error as? JournalInsightError, problem == .invalidResponse {
                    failure = JournalInsightError.catalog.errorDescription
                } else {
                    failure = (error as? LocalizedError)?.errorDescription ?? JournalInsightError.catalog.errorDescription
                }
            }
            request = nil
        }
    }

    private func save() {
        do {
            guard provider.accepts(destination.model) else { throw JournalInsightError.model }
            if !key.isEmpty { try InsightKey.save(key, for: provider) }
            try destination.save(in: book.insightDefaults)
            clearInput()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
