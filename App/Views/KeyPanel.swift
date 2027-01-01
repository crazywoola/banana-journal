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
    @State private var discarding = false
    @State private var pendingProvider: InsightProvider?
    @FocusState private var editingModel: Bool
    @FocusState private var editingKey: Bool

    private var destination: InsightPreferences {
        InsightPreferences(provider: provider, model: model)
    }

    private var modelChoices: [String] { catalog ?? provider.presets }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            JournalSheetHeader(title: "关联洞察") { leaveProvider() }
                .padding(.horizontal, JournalStyle.sheetInset)
                .padding(.top, JournalStyle.Space.regular).padding(.bottom, JournalStyle.Space.medium)
            SettingsDocument(limit: failure == nil ? 500 : 430, spacing: JournalStyle.Space.medium) {
                HStack {
                    Text("供应商").font(JournalStyle.TypeStyle.action).foregroundStyle(Color.ink)
                    Spacer(minLength: JournalStyle.Space.small)
                    Picker("供应商", selection: Binding(get: { provider }, set: { leaveProvider(for: $0) })) {
                        ForEach(InsightProvider.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .disabled(request != nil)
                }
                credential
                modelSelection
                HStack(alignment: .top, spacing: JournalStyle.Space.small) {
                    Image(systemName: JournalIcon.privacy).foregroundStyle(Color.leaf)
                        .frame(width: 20).accessibilityHidden(true)
                    privacy
                }
                journalAccess
            }
            VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
                if let failure {
                    SettingsNotice(failure, warning: true)
                }
                HStack {
                    if configured {
                        Button(role: .destructive) { removing = true } label: {
                            Text("移除密钥").font(JournalStyle.TypeStyle.action).foregroundStyle(Color.destructive)
                                .padding(.horizontal, JournalStyle.Space.small)
                                .frame(minHeight: JournalStyle.actionHeight)
                        }
                        .buttonStyle(JournalActionStyle(hover: .destructive.opacity(0.08), pressed: .destructive.opacity(0.15)))
                        .disabled(request != nil)
                    }
                    Spacer()
                    Button(key.isEmpty ? "保存设置" : "保存密钥", action: save)
                        .buttonStyle(JournalButton())
                        .disabled(request != nil || !provider.accepts(destination.model))
                }
            }
            .settingsFooter()
        }
        .settingsSheet()
        .foregroundStyle(Color.ink).tint(Color.leaf)
        .interactiveDismissDisabled(!key.isEmpty)
        .onAppear { select(InsightPreferences.load(in: book.insightDefaults).provider) }
        .onDisappear(perform: clearInput)
        .onChange(of: phase) { if phase == .background { clearInput() } }
        .confirmationDialog("放弃尚未保存的 \(provider.rawValue) 密钥？", isPresented: $discarding, titleVisibility: .visible) {
            Button("放弃输入", role: .destructive) {
                if let pendingProvider { select(pendingProvider) } else { dismiss() }
            }
            Button("继续编辑", role: .cancel) {}
        }
        .confirmationDialog("移除本机的 \(provider.rawValue) 密钥？", isPresented: $removing, titleVisibility: .visible) {
            Button("移除密钥", role: .destructive) {
                do { try InsightKey.remove(provider); clearInput(); dismiss() }
                catch { failure = error.localizedDescription }
            }
        } message: {
            Text("保留日记和其他供应商的配置。要撤销密钥，请前往 \(provider.rawValue) 账户。")
        }
    }

    private var journalAccess: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack {
                Text("先写下来，AI 随你选。")
                    .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                #if os(macOS)
                Spacer()
                Button {
                    failure = book.revealJournalFolder()
                } label: {
                    Label("在访达中打开 Journals", systemImage: JournalIcon.folder)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                }
                .buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf)
                .padding(.trailing, -JournalStyle.Space.small)
                .accessibilityIdentifier("insight.reveal-journals")
                #endif
            }
            Text("写日记无需设置 AI。也可以用自己的 AI 工具打开 Journals，读取 Markdown。授权前请核对上传范围，或只复制想分享的几篇。")
                .accessibilityIdentifier("insight.own-ai")
            #if os(iOS)
            Label("文件 → 我的 iPhone 或 iPad → 蕉记 → Journals", systemImage: JournalIcon.folder)
                .foregroundStyle(Color.leaf)
            #endif
        }
        .font(JournalStyle.TypeStyle.caption)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(JournalStyle.Space.medium)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
    }

    private var credential: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack {
                Text(provider.rawValue + " API Key").font(JournalStyle.TypeStyle.action)
                    .foregroundStyle(Color.ink).layoutPriority(1)
                Spacer(minLength: 0)
                if configured {
                    Label("已保存在本机", systemImage: JournalIcon.protected)
                        .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.leaf)
                }
            }
            SecureField("API Key", text: $key,
                        prompt: Text(configured ? "输入新密钥以替换" : "粘贴你的密钥").foregroundColor(.hint))
                .id(provider)
                .accessibilityLabel(provider.rawValue + " API Key")
                .privacySensitive().autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .focused($editingKey)
                .journalField(focused: editingKey)
                .disabled(request != nil)
                .onChange(of: key) { catalog = nil; failure = nil }
            Text("密钥按供应商分开保存在本机钥匙串，不会同步到其他设备。")
                .font(JournalStyle.TypeStyle.caption)
        }
    }

    private var modelSelection: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
            HStack {
                Text("文本模型").font(JournalStyle.TypeStyle.action).foregroundStyle(Color.ink)
                Spacer()
                if request != nil {
                    ProgressView().controlSize(.small)
                    Button(action: cancel) {
                        Text("取消").padding(.horizontal, JournalStyle.Space.small)
                            .frame(minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf)
                } else {
                    Button(action: fetch) {
                        Label(catalog == nil ? "获取模型" : "刷新模型", systemImage: JournalIcon.refresh)
                            .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf)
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
                    .frame(maxWidth: .infinity, minHeight: JournalStyle.fieldHeight)
                    .contentShape(Rectangle())
            }
            .quietMenu()
            .paperSurface()
            .accessibilityLabel(manual ? "手动输入…" : model)
            .accessibilityIdentifier("insight.models")
            if manual {
                TextField("模型 ID", text: $model,
                          prompt: Text("模型 ID，例如 " + provider.defaultModel).foregroundColor(.hint))
                    .accessibilityIdentifier("insight.customModel")
                    .focused($editingModel)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                    .journalField(focused: editingModel)
                    .onChange(of: model) { failure = nil }
            }
            if manual && !destination.model.isEmpty && !provider.accepts(destination.model) {
                Text("请填写 \(provider.rawValue) 的文本模型 ID。")
                    .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.caution)
            } else if let catalog {
                Text(catalog.contains(destination.model) ? "获取到 \(catalog.count) 个文本模型候选。"
                     : "当前模型不在返回的列表中，请核对模型 ID 或重新选择。")
                    .font(JournalStyle.TypeStyle.caption)
            } else {
                Text("获取列表仅使用 \(provider.rawValue) 密钥，不会发送日记。")
                    .font(JournalStyle.TypeStyle.caption)
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            Text("确认后，所选日期与正文会发给 \(provider.rawValue)。图谱洞察会附上中心主题，长文可能分次整理并汇总摘要。按 API 用量计费。")
            switch provider {
            case .openAI:
                privacyLink("OpenAI 数据保留说明 ↗", destination: URL(string: "https://developers.openai.com/api/docs/guides/your-data")!)
            case .deepSeek:
                privacyLink("DeepSeek API 说明 ↗", destination: URL(string: "https://api-docs.deepseek.com/zh-cn/")!)
            }
        }.font(JournalStyle.TypeStyle.caption)
    }

    private func privacyLink(_ title: String, destination: URL) -> some View {
        Link(destination: destination) {
            Text(verbatim: title).padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.tool)
        }
        .buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf)
        .padding(.leading, -JournalStyle.Space.small)
    }

    private func leaveProvider(for next: InsightProvider? = nil) {
        guard next != provider else { return }
        if !key.isEmpty {
            pendingProvider = next
            discarding = true
        } else if let next {
            select(next)
        } else {
            dismiss()
        }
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
