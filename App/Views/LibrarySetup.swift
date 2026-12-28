import SwiftUI

struct LibrarySetup: View {
    @Environment(Notebook.self) private var book
    let onImport: () -> Void

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                setup(compact: viewport.size.height < 620)
                    .frame(maxWidth: JournalStyle.panelWidth)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                    .journalScrollContent()
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.canvas.ignoresSafeArea()).foregroundStyle(Color.ink)
        .font(JournalStyle.TypeStyle.body)
    }

    private func setup(compact: Bool) -> some View {
        let spacing = compact ? JournalStyle.Space.medium : JournalStyle.Space.regular
        return VStack(spacing: spacing) {
            Image("Landscape").resizable().aspectRatio(3, contentMode: .fit)
                .frame(maxWidth: compact ? 204 : 316).accessibilityHidden(true)
            if book.mode == .local {
                Text("给日记选个家").font(JournalStyle.TypeStyle.heading).accessibilityAddTraits(.isHeader)
                Text("选择 iCloud 云盘中的私人位置，蕉记会在那里新建「蕉记」文件夹。换设备时，连接同一个文件夹即可。")
                    .multilineTextAlignment(.center).foregroundStyle(Color.quiet).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: JournalStyle.Space.medium) {
                    folder("Journals", "每日 Markdown", JournalIcon.file)
                    folder("Media", "图片与视频原件", JournalIcon.mediaFolder)
                    folder("Database", "SQLite 数据库", JournalIcon.database)
                    folder("Backups", "最近 3 个旧版本", JournalIcon.history)
                }
                .padding(spacing)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
                VStack(spacing: JournalStyle.Space.tight) {
                    CloudFolderPicker()
                    later
                }
            } else {
                Text(book.syncing ? "正在整理文件…" : book.syncIssue == nil ? "日记库已连接" : "还差一步")
                    .font(.title2.bold())
                if book.syncing {
                    ProgressView().progressViewStyle(.linear)
                    if book.syncIssue != nil { later }
                } else if let issue = book.syncIssue {
                    Text(issue).foregroundStyle(Color.caution).multilineTextAlignment(.center)
                    Button("重试") { book.sync() }.buttonStyle(JournalButton())
                    VStack(spacing: JournalStyle.Space.tight) {
                        SetupAction(title: "重新选择文件夹") { book.disconnect() }
                        later
                    }
                } else {
                    Text("已有的记录已合并。也可以从 Logseq 继续导入。")
                        .foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                    Button("开始记录") { book.finishSetup(); book.compose() }.buttonStyle(JournalButton())
                    SetupAction(title: "导入 Logseq 日记") { onImport(); book.finishSetup() }
                }
            }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, JournalStyle.gutter)
        .padding(.vertical, compact ? JournalStyle.Space.regular : JournalStyle.Space.large)
    }

    private var later: some View {
        SetupAction(title: book.mode == .local ? "先在本机使用" : "稍后处理", color: .quiet) { book.finishSetup() }
    }

    private func folder(_ name: String, _ description: String, _ icon: String) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Image(systemName: icon).frame(width: 20).foregroundStyle(Color.leaf).accessibilityHidden(true)
            Text(verbatim: name).fontWeight(.medium).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: description).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CloudFolderPicker: View {
    @Environment(Notebook.self) private var book
    @State private var creating = true
    @State private var picking = false
    @State private var issue: String?

    var body: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Text(book.entries.isEmpty ? "文件为明文，密钥与草稿只保存在本机。" :
                "连接后，当前库的 \(book.entries.count) 条记录（含回收站）和媒体原件会以明文备份到 iCloud。")
                .font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let issue { Text(issue).font(.callout).foregroundStyle(Color.caution).multilineTextAlignment(.center) }
            Button { creating = true; picking = true } label: {
                Label("在 iCloud 创建日记库", systemImage: JournalIcon.cloud)
                    .frame(maxWidth: .infinity, minHeight: JournalStyle.fieldHeight)
            }.buttonStyle(JournalButton())
            ViewThatFits(in: .horizontal) {
                HStack(spacing: JournalStyle.Space.small) { connections }.fixedSize()
                VStack(spacing: JournalStyle.Space.tight) { connections }
            }
        }
        .disabled(book.readOnly || book.syncing)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do { issue = nil; try book.useFolder(result.get(), create: creating) }
            catch { if (error as? CocoaError)?.code != .userCancelled { issue = error.localizedDescription } }
        }
    }

    @ViewBuilder private var connections: some View {
        if book.hasLegacyFolder {
            SetupAction(title: "沿用原文件夹") {
                do { issue = nil; try book.reuseFolder() }
                catch { issue = "原目录无法验证，请重新选择 iCloud 云盘中的文件夹。" }
            }
        }
        SetupAction(title: "连接已有文件夹") { creating = false; picking = true }
    }
}

private struct SetupAction: View {
    let title: String
    var color = Color.leaf
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(JournalStyle.TypeStyle.body).foregroundStyle(color)
                .padding(.horizontal, JournalStyle.Space.medium)
                .frame(minHeight: JournalStyle.actionHeight)
        }
        .buttonStyle(JournalActionStyle())
    }
}
