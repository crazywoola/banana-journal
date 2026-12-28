import SwiftUI

struct LibrarySetup: View {
    @Environment(Notebook.self) private var book
    let onImport: () -> Void

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                setup
                    .frame(maxWidth: JournalStyle.panelWidth)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.canvas.ignoresSafeArea()).foregroundStyle(Color.ink)
        .font(JournalStyle.TypeStyle.body)
    }

    private var setup: some View {
        VStack(spacing: JournalStyle.Space.regular) {
            Image("Landscape").resizable().scaledToFit().frame(maxWidth: 316).accessibilityHidden(true)
            if book.mode == .local {
                Text("给日记选个家").font(.system(size: 26, weight: .semibold, design: .serif))
                Text("选择 iCloud 云盘中的私人位置，蕉记会在那里新建「蕉记」文件夹。换设备时，连接同一个文件夹即可。")
                    .multilineTextAlignment(.center).foregroundStyle(Color.quiet).lineSpacing(4)
                VStack(spacing: 10) {
                    folder("Journals", "每日 Markdown", JournalIcon.file)
                    folder("Media", "图片与视频原件", JournalIcon.mediaFolder)
                    folder("Database", "SQLite 数据库", JournalIcon.database)
                    folder("Backups", "最近 3 个旧版本", JournalIcon.history)
                }.padding(17).background(Color.panel, in: RoundedRectangle(cornerRadius: 15))
                CloudFolderPicker()
            } else {
                Text(book.syncing ? "正在整理文件…" : book.syncIssue == nil ? "日记库已连接" : "还差一步")
                    .font(.title2.bold())
                if book.syncing {
                    ProgressView().progressViewStyle(.linear)
                } else if let issue = book.syncIssue {
                    Text(issue).foregroundStyle(.orange)
                    Button("重试") { book.sync() }.buttonStyle(JournalButton())
                    Button("重新选择文件夹") { book.disconnect() }.buttonStyle(.plain)
                } else {
                    Text("已有的记录已合并。也可以从 Logseq 继续导入。")
                        .foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                    Button("开始记录") { book.finishSetup(); book.compose() }.buttonStyle(JournalButton())
                    Button("导入 Logseq 日记") { onImport(); book.finishSetup() }
                        .buttonStyle(.plain).foregroundStyle(Color.leaf)
                }
            }
            if book.mode == .local || book.syncIssue != nil {
                Button(book.mode == .local ? "先在本机使用" : "稍后处理") { book.finishSetup() }
                    .buttonStyle(.plain).foregroundStyle(Color.quiet).padding(.vertical, JournalStyle.Space.tight)
            }
        }.frame(maxWidth: .infinity).padding(.horizontal, 28).padding(.vertical, 22)
    }

    private func folder(_ name: String, _ description: String, _ icon: String) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 21).foregroundStyle(Color.leaf)
            Text(name).fontWeight(.medium)
            Spacer()
            Text(description).font(.system(size: 13)).foregroundStyle(Color.quiet)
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
                .font(.caption).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
            if let issue { Text(issue).font(.callout).foregroundStyle(.orange) }
            Button { creating = true; picking = true } label: {
                Label("在 iCloud 创建日记库", systemImage: JournalIcon.cloud)
                    .frame(maxWidth: .infinity).padding(.vertical, 5)
            }.buttonStyle(JournalButton())
            HStack(spacing: 20) {
                if book.hasLegacyFolder {
                    Button("沿用原文件夹") {
                        do { issue = nil; try book.reuseFolder() }
                        catch { issue = "原目录无法验证，请重新选择 iCloud 云盘中的文件夹。" }
                    }
                }
                Button("连接已有文件夹") { creating = false; picking = true }
            }.buttonStyle(.plain).foregroundStyle(Color.leaf)
        }
        .disabled(book.readOnly || book.syncing)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do { issue = nil; try book.useFolder(result.get(), create: creating) }
            catch { if (error as? CocoaError)?.code != .userCancelled { issue = error.localizedDescription } }
        }
    }
}
