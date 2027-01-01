import SwiftUI
import JournalCore

/// Changing workspaces discards the previous shelf, editor and in-flight results together.
struct JournalCollections: View {
    @Environment(Notebook.self) private var book

    var body: some View {
        CollectionBrowser(workspace: book.workspaceID).id(book.workspaceID)
    }
}

private enum Volume: Identifiable, Equatable {
    case all, stars, media, saved(SavedCollection)

    var id: String {
        switch self {
        case .all: "preset.all"
        case .stars: "preset.starred"
        case .media: "preset.media"
        case .saved(let item): item.id.uuidString
        }
    }

    var name: String {
        switch self {
        case .all: "全部手记"
        case .stars: "星标集"
        case .media: "光影集"
        case .saved(let item): item.name
        }
    }

    var subtitle: String {
        switch self {
        case .all: "按日记日期，收录所有记录"
        case .stars: "加过星标的记录"
        case .media: "有图片或视频的记录"
        case .saved(let item):
            [item.keyword.isEmpty ? nil : "含「\(item.keyword)」",
             item.topic.isEmpty ? nil : "话题「\(item.topic)」",
             item.starred ? "已加星标" : nil, item.withMedia ? "有附件" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    var symbol: String {
        switch self {
        case .all: JournalIcon.thought
        case .stars: JournalIcon.starred
        case .media: JournalIcon.sunrise
        case .saved(let item):
            if item.withMedia { JournalIcon.mediaFolder }
            else if item.starred { JournalIcon.starred }
            else if !item.topic.isEmpty { JournalIcon.link }
            else { JournalIcon.journal }
        }
    }

    var identifier: String {
        if case .saved = self { return "collections.cover" }
        return "collections." + id
    }
}

private struct CollectionBrowser: View {
    @Environment(Notebook.self) private var book
    let workspace: UUID
    @State private var saved = [SavedCollection]()
    @State private var selectedID: String?
    @State private var editor: SavedCollection?
    @State private var deleting: SavedCollection?
    @State private var reader: JournalReference?
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var results: Results?
    @State private var shelfWidth: CGFloat = 0

    private struct Query: Equatable {
        let volume: Volume
        let revision: Int
    }

    private struct Results {
        let query: Query
        let ids: [UUID]
    }

    private var volumes: [Volume] { saved.map(Volume.saved) + [.all, .stars, .media] }
    private var editable: Bool {
        !loadFailed && !book.readOnly && !book.resettingWorkspace && workspace == book.workspaceID
    }

    var body: some View {
        let shelf = volumes
        let current = shelf.first { $0.id == selectedID } ?? shelf[0]
        let query = Query(volume: current, revision: book.libraryRevision)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                toolbar(shelf, current: current)
                bookshelf(shelf, current: current, width: shelfWidth)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shelfWidth = $0 }
                if loadFailed {
                    Text("未能读取本机的选集，已保留原文件。暂时只能浏览预设选集。")
                        .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.caution)
                        .padding(.bottom, JournalStyle.Space.medium)
                }
                let ids = results?.query == query ? results?.ids : nil
                summary(current, count: ids?.count)
                if let ids {
                    if ids.isEmpty {
                        JournalPageEmpty(title: "这一册还是空的", detail: emptyHint(current), icon: current.symbol)
                    }
                    ForEach(ids, id: \.self) { id in
                        if let entry = book.referenceTarget(id) { row(entry) }
                    }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 92)
                }
            }
            .padding(.bottom, JournalStyle.Space.large)
            .journalScrollContent()
        }
        .scrollBounceBehavior(.basedOnSize)
        .task(id: query) { await refresh(query) }
        .foregroundStyle(Color.ink)
        .onAppear {
            do { saved = try CollectionShelf.read(at: book.collectionURL); loadFailed = false }
            catch { saved = []; loadFailed = true }
        }
        .sheet(item: $reader) { EntryReferenceReader(reference: $0) }
        .sheet(item: $editor) { item in
            CollectionEditor(value: item, saved: saved) { updated in
                var list = saved
                if let index = list.firstIndex(where: { $0.id == updated.id }) {
                    list[index] = updated
                } else {
                    list.insert(updated, at: 0)
                }
                guard persist(list) else { return false }
                selectedID = Volume.saved(updated).id
                return true
            }
        }
        .alert("删除选集？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if persist(saved.filter { $0.id != item.id }) { selectedID = nil }
                else { saveFailed = true }
            }
        } message: { item in
            Text("移除「\(item.name)」的筛选条件，所有日记和附件都会保留。")
        }
        .alert("未能删除选集", isPresented: $saveFailed) { Button("好") {} }
        message: { Text("请重新打开「选集」并重试。原文件已保留。") }
    }

    private func toolbar(_ shelf: [Volume], current: Volume) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Menu {
                Picker("切换选集", selection: Binding(get: { current.id }, set: { selectedID = $0 })) {
                    ForEach(shelf) { volume in
                        Label(volume.name, systemImage: volume.symbol).tag(volume.id)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text("我的书架").font(JournalStyle.TypeStyle.section)
                    Image(systemName: JournalIcon.expand).font(JournalStyle.menuChevron)
                        .foregroundStyle(Color.quiet)
                }
                .padding(.horizontal, JournalStyle.Space.tight).frame(minHeight: JournalStyle.tool)
            }
            .quietMenu().help("切换选集")
            .accessibilityLabel("切换选集").accessibilityValue(current.name)
            .accessibilityIdentifier("collections.menu")
            Spacer(minLength: 4)
            Button { editor = SavedCollection() } label: {
                Label("新建选集", systemImage: JournalIcon.add)
            }
            .buttonStyle(JournalButton(primary: false))
            .accessibilityIdentifier("collections.new")
            .disabled(!editable || saved.count >= SavedCollection.capacity)
        }
        .padding(.vertical, JournalStyle.Space.small)
    }

    private func bookshelf(_ shelf: [Volume], current: Volume, width: CGFloat) -> some View {
        let spacing: CGFloat = width > 540 ? 22 : 12
        let columns = max(3, min(shelf.count, Int((width - 12 + spacing) / (118 + spacing))))
        let cover = min(150, max(90, (width - spacing * CGFloat(columns - 1) - 12) / CGFloat(columns)))
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(shelf) { volume in
                        let active = current.id == volume.id
                        Button { selectedID = volume.id } label: {
                            BookCover(volume: volume, active: active, width: cover)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(volume.name)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier(volume.identifier)
                        .help(volume.name)
                        .id(volume.id)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, JournalStyle.Space.medium)
                .padding(.bottom, 4)
                .journalScrollContent()
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: current.id) { _, id in proxy.scrollTo(id) }
        }
        .overlay(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2).fill(Color.hairline).frame(height: 4)
                .shadow(color: Color.softShadow, radius: 4, y: 3).allowsHitTesting(false)
        }
        .padding(.bottom, JournalStyle.Space.large)
    }

    private func summary(_ volume: Volume, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            HStack(spacing: JournalStyle.Space.small) {
                Text(verbatim: volume.name).font(JournalStyle.TypeStyle.sheetTitle).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if let count {
                    Text("\(count) 条").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                        .monospacedDigit().fixedSize().accessibilityIdentifier("collections.count")
                }
                Spacer(minLength: 0)
                if case .saved(let item) = volume {
                    ToolButton(icon: JournalIcon.edit, label: "编辑选集") { editor = item }
                        .accessibilityIdentifier("collections.edit").disabled(!editable)
                    ToolButton(icon: JournalIcon.trash, label: "删除选集") { deleting = item }
                        .accessibilityIdentifier("collections.delete").disabled(!editable)
                }
            }
            Text(verbatim: volume.subtitle).font(JournalStyle.TypeStyle.label).lineSpacing(3)
                .foregroundStyle(Color.quiet).lineLimit(3).help(volume.subtitle)
            Divider().padding(.top, JournalStyle.Space.small)
        }
    }

    private func row(_ entry: JournalEntry) -> some View {
        Button { reader = JournalReference(entry.id) } label: {
            HStack(spacing: JournalStyle.Space.medium) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(verbatim: entry.day).monospacedDigit()
                        if entry.isStarred { Image(systemName: JournalIcon.starred).foregroundStyle(Color.sunshine) }
                        if !entry.media.isEmpty { Image(systemName: JournalIcon.mediaFolder) }
                    }.font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    let text = entry.text.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    Text(verbatim: text.isEmpty ? entry.mediaSummary : text)
                        .font(JournalStyle.TypeStyle.body).lineSpacing(3).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: JournalIcon.forward).font(JournalStyle.TypeStyle.caption)
                    .foregroundStyle(Color.hint).accessibilityHidden(true)
            }.padding(.vertical, JournalStyle.Space.medium).padding(.horizontal, JournalStyle.Space.small)
        }
        .buttonStyle(JournalActionStyle())
        .accessibilityIdentifier("collections.entry")
    }

    private func emptyHint(_ volume: Volume) -> String {
        switch volume {
        case .all: "写下第一条日记，这里就会有新的篇章。"
        case .stars: "给一条记录加上星标，它就会出现在这里。"
        case .media: "在日记里加一张照片或一段视频，翻开这本光影集。"
        case .saved: "日记符合上面的条件就会自动收录。也可以点铅笔修改条件。"
        }
    }

    private func persist(_ updated: [SavedCollection]) -> Bool {
        guard editable else { return false }
        do {
            try CollectionShelf.save(updated, replacing: saved, at: book.collectionURL)
            saved = updated
            return true
        } catch { return false }
    }

    private func refresh(_ query: Query) async {
        let filtered: [UUID]
        switch query.volume {
        case .saved(let item):
            let matches = item.keyword.isEmpty ? nil : Set(await book.referenceResults(item.keyword, excluding: nil))
            guard !Task.isCancelled else { return }
            filtered = book.entries.compactMap { entry in
                item.includes(entry, keywordMatches: matches, hasTopic: book.hasTopic) ? entry.id : nil
            }
        case .all, .stars, .media:
            filtered = book.entries.compactMap { entry in
                guard entry.deletedAt == nil,
                      query.volume != .stars || entry.isStarred,
                      query.volume != .media || !entry.media.isEmpty else { return nil }
                return entry.id
            }
        }
        guard !Task.isCancelled, workspace == book.workspaceID, query.revision == book.libraryRevision else { return }
        results = Results(query: query, ids: filtered)
    }
}

/// A cloth spine, a stitched rule and a different engraved endpaper for each volume.
private struct BookCover: View {
    let volume: Volume
    let active: Bool
    let width: CGFloat
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var colors: (paper: Color, ink: Color) {
        switch volume {
        case .all: (.pine, .onPine)
        case .stars: (.honey, .onHoney)
        case .media: (.selection, .pine)
        case .saved(let item):
            if item.withMedia { (.panel, .pine) }
            else if item.starred { (.honey, .onHoney) }
            else if !item.topic.isEmpty { (.selection, .pine) }
            else { (.paper, .pine) }
        }
    }

    var body: some View {
        let height = width * 1.16
        let binding = width * 0.08
        let paper = RoundedRectangle(cornerRadius: 5, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: volume.symbol).font(.system(size: min(18, width * 0.15)))
            Text(verbatim: volume.name)
                .font(.system(size: min(20, width * 0.15), weight: .semibold, design: .serif))
                .multilineTextAlignment(.leading).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.leading, binding * 2).padding(.trailing, 8).padding(.top, width * 0.15)
        .foregroundStyle(colors.ink)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(alignment: .bottom) { engraving.frame(height: height * 0.34) }
        .overlay(alignment: .leading) {
            Rectangle().fill(colors.ink.opacity(0.08)).frame(width: binding)
                .overlay(alignment: .trailing) { Rectangle().fill(colors.ink.opacity(0.22)).frame(width: 1) }
        }
        .overlay(alignment: .topTrailing) {
            if active {
                Image(systemName: "bookmark.fill").font(.system(size: 19))
                    .foregroundStyle(volume.symbol == JournalIcon.starred ? Color.onHoney : volume == .all ? Color.honey : Color.pine)
                    .padding(.trailing, 8).offset(y: -3)
            }
        }
        .background(colors.paper)
        .clipShape(paper)
        .overlay(paper.strokeBorder(colors.ink.opacity(active ? 0.4 : 0.12)))
        .shadow(color: Color.ink.opacity(0.09), radius: 2, x: 2, y: 1)
        .offset(y: active ? -5 : hovered ? -3 : 0)
        .overlay(alignment: .bottom) {
            if active { Capsule().fill(Color.leaf).frame(height: 3).padding(.horizontal, 4) }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: hovered)
        .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: active)
    }

    private var engraving: some View {
        let ink = colors.ink
        return Canvas { context, size in
            let w = size.width, h = size.height
            let origin = CGPoint(x: w * 0.68, y: h * 0.45)
            if volume.symbol == JournalIcon.starred {
                for i in 0..<30 {
                    let a = Double(i) * .pi / 15
                    var ray = Path()
                    ray.move(to: CGPoint(x: origin.x + 8 * cos(a), y: origin.y + 8 * sin(a)))
                    let radius = i.isMultiple(of: 3) ? h * 0.42 : h * 0.30
                    ray.addLine(to: CGPoint(x: origin.x + radius * cos(a), y: origin.y + radius * sin(a)))
                    context.stroke(ray, with: .color(ink.opacity(0.7)), lineWidth: 1)
                }
                context.fill(Path(ellipseIn: CGRect(x: origin.x - 5, y: origin.y - 5, width: 10, height: 10)),
                             with: .color(ink))
            } else if volume.symbol == JournalIcon.link {
                for i in 0..<3 {
                    let bounds = CGRect(x: origin.x - 15 + CGFloat(i) * 8, y: origin.y - 12, width: 14, height: 14)
                    context.stroke(Path(ellipseIn: bounds), with: .color(ink.opacity(0.70)), lineWidth: 1)
                }
            } else {
                let sun = CGRect(x: origin.x - 8, y: origin.y - 11, width: 16, height: 16)
                context.fill(Path(ellipseIn: sun), with: .color(volume == .all ? .honey : ink.opacity(0.6)))
            }
            for i in 0..<8 {
                let y = h * 0.50 + CGFloat(i) * 4
                var line = Path()
                line.move(to: CGPoint(x: -2, y: y))
                line.addCurve(to: CGPoint(x: w + 2, y: y + 4),
                              control1: CGPoint(x: w * 0.33, y: y - h * 0.9 + CGFloat(i) * 2),
                              control2: CGPoint(x: w * 0.59, y: y + h * 1.12))
                context.stroke(line, with: .color(ink.opacity(0.35)), lineWidth: 0.8)
            }
        }
    }
}

private struct CollectionEditor: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State var value: SavedCollection
    let saved: [SavedCollection]
    let save: (SavedCollection) -> Bool
    @State private var failed = false
    @FocusState private var focused: Input?
    private enum Input { case name, keyword, topic }

    private var title: String { saved.contains { $0.id == value.id } ? "编辑选集" : "新建选集" }
    private var feedback: String? {
        let item = value.normalized
        if item.name.count > SavedCollection.nameLimit { return "名称最多 \(SavedCollection.nameLimit) 个字。" }
        if saved.contains(where: { $0.id != item.id && $0.name.lowercased() == item.name.lowercased() })
            || ["全部手记", "星标集", "光影集"].contains(item.name) {
            return "书架上已有这本选集，请换个名称。"
        }
        if item.keyword.count > SavedCollection.termLimit || item.topic.count > SavedCollection.termLimit {
            return "关键词和话题各最多 \(SavedCollection.termLimit) 个字。"
        }
        if !item.hasRules { return "至少选一个条件，符合条件的日记会自动加入。" }
        return nil
    }

    var body: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            JournalSheetHeader(title: title) { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset)
            ScrollView {
                VStack(alignment: .leading, spacing: JournalStyle.Space.regular) {
                    field("名称", hint: "例如，河边的散步", text: $value.name, type: .name, id: "name")
                    field("关键词", hint: "查找日记正文", text: $value.keyword, type: .keyword, id: "keyword")
                    VStack(alignment: .leading, spacing: 4) {
                        field("话题", hint: "输入完整话题名", text: $value.topic, type: .topic, id: "topic")
                        suggestions
                    }
                    HStack(spacing: JournalStyle.Space.small) {
                        filter("仅星标", icon: JournalIcon.starred, enabled: $value.starred, id: "starred")
                        filter("有附件", icon: JournalIcon.mediaFolder, enabled: $value.withMedia, id: "media")
                    }
                    Text(feedback ?? "同时符合这些条件的记录会自动加入。选集仅保存在本机。")
                        .font(JournalStyle.TypeStyle.label).lineSpacing(3).foregroundStyle(Color.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, JournalStyle.sheetInset)
                .journalScrollContent()
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: JournalStyle.Space.medium) {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(JournalButton(primary: false))
                    .keyboardShortcut(.cancelAction)
                Button("保存选集") {
                    if save(value.normalized) { dismiss() } else { failed = true }
                }
                .buttonStyle(JournalButton())
                .accessibilityIdentifier("collections.save")
                .disabled(feedback != nil || !value.normalized.isValid || book.readOnly || book.resettingWorkspace)
            }
            .padding(.horizontal, JournalStyle.sheetInset)
        }
        .padding(.vertical, JournalStyle.Space.regular)
        .sheetSize(450, 500)
        .foregroundStyle(Color.ink)
        .alert("未能保存选集", isPresented: $failed) { Button("好") {} }
        message: { Text("请检查本机存储空间，或重新打开「选集」后重试。原文件已保留。") }
    }

    private func field(_ label: String, hint: String, text: Binding<String>, type: Input, id: String) -> some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            Text(label).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
            TextField(label, text: text, prompt: Text(hint).foregroundColor(.hint))
                .focused($focused, equals: type)
                .journalField(focused: focused == type)
                .accessibilityIdentifier("collections." + id)
                #if os(macOS)
                .focusEffectDisabled()
                #else
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
        }
    }

    @ViewBuilder private var suggestions: some View {
        let term = value.normalized.topic
        let names = book.frequentTopics.lazy.filter {
            term.isEmpty || $0.localizedCaseInsensitiveContains(term)
        }.prefix(5)
        if !names.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(names), id: \.self) { name in
                        Button { value.topic = name; focused = nil } label: {
                            Text(verbatim: name).font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, minHeight: JournalStyle.tool)
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(JournalActionStyle(selected: term == name))
                        .help(name)
                    }
                }
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private func filter(_ title: String, icon: String, enabled: Binding<Bool>, id: String) -> some View {
        Button { enabled.wrappedValue.toggle() } label: {
            Label(title, systemImage: icon).font(JournalStyle.TypeStyle.label)
                .foregroundStyle(enabled.wrappedValue ? Color.onPine : .quiet)
                .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: JournalStyle.actionHeight)
                .background(enabled.wrappedValue ? Color.pine : .panel,
                            in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
        }
        .buttonStyle(JournalActionStyle(radius: JournalStyle.Radius.button))
        .accessibilityAddTraits(enabled.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier("collections." + id)
    }
}
