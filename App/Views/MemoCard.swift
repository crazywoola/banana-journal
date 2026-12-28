import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import JournalCore

/// The exported item holds only the composited pixels. A journal entry,
/// a bookmark or the original photo URL never enters the share sheet.
private struct MemoPNG: Transferable {
    let bytes: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.bytes }
            .suggestedFileName("蕉记卡片.png")
    }
}

struct MemoCard: View {
    let entry: JournalEntry
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var style = MemoStyle.hills
    @State private var showDate = true
    @State private var showMood = false
    @State private var useCover = false
    @State private var coverIndex = 0
    @State private var copy: String?
    @State private var editingCopy = false
    @State private var rendered: MemoResult?
    @State private var expanded = false
    @State private var exporting = false
    @State private var message: String?

    private struct Request: Equatable {
        let style: MemoStyle
        let date: String?
        let mood: String?
        let text: String
        let cover: Int?
    }
    private struct MemoResult {
        let request: Request
        let result: Result<MemoArtwork, MemoError>
    }

    private var request: Request? {
        guard let copy else { return nil }
        return Request(style: style, date: showDate ? MemoText.date(entry.day) : nil,
                       mood: showMood ? mood : nil, text: copy, cover: useCover ? coverIndex : nil)
    }
    private var mood: String? {
        JournalMood.all.first { $0.emoji == entry.mood }?.emoji
    }

    // Hide old pixels immediately when a privacy option changes, including
    // while an asynchronous thumbnail or an image encode is outstanding.
    private var current: Result<MemoArtwork, MemoError>? {
        guard let rendered, rendered.request == request else { return nil }
        return rendered.result
    }
    private var output: MemoArtwork? { try? current?.get() }

    var body: some View {
        VStack(spacing: 0) {
            JournalSheetHeader(title: "分享卡片") { dismiss() }
                .padding(.horizontal, JournalStyle.sheetInset).padding(.vertical, JournalStyle.Space.regular)
            GeometryReader { bounds in
                if bounds.size.width >= 630 {
                    HStack(spacing: 20) {
                        preview
                        VStack(spacing: JournalStyle.Space.regular) {
                            ScrollView { options.journalScrollContent() }.scrollBounceBehavior(.basedOnSize)
                            actions
                        }.frame(width: 252)
                    }
                    .padding(.horizontal, JournalStyle.sheetInset)
                } else {
                    VStack(spacing: JournalStyle.Space.medium) {
                        ScrollView {
                            VStack(spacing: JournalStyle.Space.regular) {
                                previewContent(in: MemoPreview.compactBounds(bounds.size))
                                    .padding(.vertical, JournalStyle.Space.small)
                                options
                            }
                            .frame(maxWidth: .infinity)
                            .journalScrollContent()
                        }.scrollBounceBehavior(.basedOnSize)
                        actions
                    }.padding(.horizontal, JournalStyle.sheetInset)
                }
            }
            .padding(.bottom, JournalStyle.Space.regular)
        }
        .sheetSize(704, 556).foregroundStyle(Color.ink)
        .task {
            guard copy == nil else { return }
            let raw = entry.text
            let formatted = await Task.detached(priority: .userInitiated) { MemoText.format(raw) }.value
            guard !Task.isCancelled else { return }
            useCover = formatted.isEmpty && !entry.media.isEmpty
            copy = formatted
        }
        .task(id: request) { if let request { await prepare(request) } }
        .sheet(isPresented: $editingCopy) {
            MemoExcerpt(text: copy ?? "") { copy = MemoText.redact($0) }
        }
        .fileExporter(isPresented: $exporting, item: output.map { MemoPNG(bytes: $0.data) },
                      contentTypes: [.png], defaultFilename: "蕉记卡片.png") { result in
            switch result {
            case .success: message = "卡片已保存"
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { message = "保存失败，请重新选择位置。" }
            }
        }
        .alert("分享卡片", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了") { message = nil }
        } message: { Text(message ?? "") }
    }

    private var preview: some View {
        GeometryReader { bounds in
            ScrollView {
                previewContent(in: bounds.size)
                    .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(10)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
    }

    @ViewBuilder private func previewContent(in bounds: CGSize) -> some View {
        // Keep the previous dimensions, never the previous image, while a change
        // to the cover, date, or mood is being rendered. Controls stay in place.
        let pixels = try? rendered?.result.get().pixels
        let layout = MemoPreview(bounds: bounds, pixels: pixels, expanded: expanded)
        switch current {
        case .success(let card):
            let picture = card.image.resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool).strokeBorder(Color.ink.opacity(0.07)))
                .shadow(color: Color.black.opacity(0.09), radius: 7, y: 3)
                .frame(width: bounds.width, height: layout.height)
            Group {
                if layout.canExpand {
                    Button { expanded.toggle() } label: {
                        picture.contentShape(Rectangle())
                            .overlay(alignment: .topTrailing) {
                                JournalMenuIcon(icon: expanded ? "minus.magnifyingglass" : "plus.magnifyingglass")
                                    .background(Color.paper.opacity(0.9), in: Circle()).padding(4)
                            }
                    }
                    .buttonStyle(MediaThumbnailStyle())
                    .help(expanded ? "查看完整卡片" : "放大阅读")
                    .accessibilityHint(expanded ? "查看完整卡片" : "放大阅读")
                } else {
                    picture
                }
            }
            .accessibilityLabel("卡片预览")
            .accessibilityValue("\(style.title)，\(card.pixels.width) × \(card.pixels.height) 像素")
            .accessibilityIdentifier("memo-card.preview")
        case .failure(let error):
            VStack(spacing: JournalStyle.Space.medium) {
                Image(systemName: error == .tooLong ? JournalIcon.file : JournalIcon.warning)
                    .font(.title2).foregroundStyle(Color.leaf)
                Text(error.message).font(JournalStyle.TypeStyle.body).lineSpacing(4)
                    .multilineTextAlignment(.center).foregroundStyle(Color.quiet)
                if error == .tooLong {
                    Button("选择摘录") { editingCopy = true }.buttonStyle(JournalButton(primary: false))
                }
            }
            .padding(JournalStyle.Space.regular).frame(maxWidth: .infinity, minHeight: 180)
        case nil:
            ProgressView("正在制作卡片…").controlSize(.small)
                .frame(width: bounds.width, height: layout.height)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.medium) {
            Text("纸张").font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
            HStack(spacing: JournalStyle.Space.small) {
                ForEach(MemoStyle.allCases, id: \.self) { choice in
                    MemoSwatch(style: choice, selected: style == choice) { style = choice }
                }
            }
            VStack(spacing: 0) {
                Button { editingCopy = true } label: {
                    HStack {
                        Image(systemName: JournalIcon.edit).frame(width: 18).foregroundStyle(Color.leaf)
                        Text("编辑卡片文字")
                        Spacer()
                        Image(systemName: JournalIcon.forward).font(.caption).foregroundStyle(Color.hint)
                    }.frame(minHeight: JournalStyle.rowHeight).padding(.horizontal, JournalStyle.Space.small)
                }
                .buttonStyle(JournalActionStyle()).disabled(copy == nil).opacity(copy == nil ? 0.5 : 1)
                .accessibilityIdentifier("memo-card.edit")
                option("显示日期", icon: JournalIcon.calendar, isOn: $showDate, id: "date")
                if mood != nil {
                    option("显示心情", icon: JournalIcon.mood, isOn: $showMood, id: "mood")
                }
                if !entry.media.isEmpty {
                    option("添加封面", icon: "photo", isOn: $useCover, id: "media")
                    if useCover { coverChoices.padding(.horizontal, JournalStyle.Space.small) }
                }
            }
            .font(JournalStyle.TypeStyle.body).toggleStyle(.switch).controlSize(.small)
            .padding(JournalStyle.Space.tight)
            .paperSurface(radius: JournalStyle.Radius.button)
            Label {
                Text("只分享预览中的图片，不附带原文件或定位信息。")
            } icon: { Image(systemName: JournalIcon.privacy) }
            .font(JournalStyle.TypeStyle.caption).lineSpacing(3).foregroundStyle(Color.quiet)
            .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func option(_ title: String, icon: String, isOn: Binding<Bool>, id: String) -> some View {
        Divider().padding(.horizontal, JournalStyle.Space.small)
        Toggle(isOn: isOn) {
            HStack {
                Image(systemName: icon).frame(width: 18).foregroundStyle(Color.leaf)
                Text(verbatim: title)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: JournalStyle.rowHeight).padding(.horizontal, JournalStyle.Space.small).journalHover()
        .accessibilityLabel(title).accessibilityIdentifier("memo-card.\(id)")
    }

    private var coverChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.media.count > 1 {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: JournalStyle.Space.small) {
                        ForEach(entry.media.indices, id: \.self) { index in
                            let item = entry.media[index]
                            Button { coverIndex = index } label: {
                                JournalMediaThumbnail(media: item)
                                    .frame(width: 46, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .padding(3)
                                    .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.tool)
                                        .strokeBorder(index == coverIndex ? Color.leaf : .clear, lineWidth: 2))
                            }
                            .buttonStyle(MediaThumbnailStyle())
                            .accessibilityLabel(item.isVideo ? "视频封面 \(index + 1)" : "图片 \(index + 1)")
                            .accessibilityIdentifier("memo-card.media.\(index)")
                            .accessibilityAddTraits(index == coverIndex ? .isSelected : [])
                        }
                    }
                }.scrollIndicators(.never).frame(height: 52)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            if entry.media.indices.contains(coverIndex), entry.media[coverIndex].isVideo {
                Text("视频仅使用静态画面").font(.caption).foregroundStyle(Color.quiet)
            }
        }.padding(.bottom, JournalStyle.Space.small)
    }

    private var actions: some View {
        HStack(spacing: JournalStyle.Space.small) {
            Button { exporting = true } label: {
                Label("保存图片", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
            }
            .buttonStyle(JournalButton(primary: false)).disabled(output == nil)
            .accessibilityIdentifier("memo-card.save")
            if let output {
                ShareLink(item: MemoPNG(bytes: output.data),
                          preview: SharePreview("蕉记卡片", image: output.image)) {
                    Label("分享", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(JournalButton()).accessibilityIdentifier("memo-card.share")
            } else {
                Button {} label: {
                    Label("分享", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }.buttonStyle(JournalButton()).disabled(true)
            }
        }
    }

    @MainActor private func prepare(_ request: Request) async {
        let result: Result<MemoArtwork, MemoError>
        do {
            var cover: CGImage?
            if let index = request.cover {
                guard entry.media.indices.contains(index) else { throw MemoError.cover }
                cover = await JournalMediaThumbnail.load(entry.media[index], folder: book.mediaFolder, maxPixelSize: 1280)
                guard cover != nil else { throw MemoError.cover }
            }
            guard !Task.isCancelled else { return }
            let pixels = try MemoArtwork.draw(style: request.style, text: request.text,
                                              date: request.date, mood: request.mood, cover: cover)
            let bytes = try await Task.detached(priority: .userInitiated) { try MemoArtwork.png(pixels) }.value
            result = .success(MemoArtwork(pixels: pixels, data: bytes))
        } catch {
            result = .failure(error as? MemoError ?? .render)
        }
        guard !Task.isCancelled, request == self.request else { return }
        rendered = MemoResult(request: request, result: result)
    }
}

/// Only the on-screen preview is scaled down. The shared PNG stays at 3×.
struct MemoPreview {
    let height: CGFloat
    let canExpand: Bool

    static func compactBounds(_ size: CGSize) -> CGSize {
        // Reserve the action bar and at least the paper selector on a small phone.
        CGSize(width: min(310, max(0, size.width - 40)), height: min(360, max(180, size.height - 250)))
    }

    init(bounds: CGSize, pixels: CGImage?, expanded: Bool) {
        guard let pixels else {
            height = min(180, bounds.height)
            canExpand = false
            return
        }
        let fullHeight = bounds.width * CGFloat(pixels.height) / CGFloat(pixels.width)
        canExpand = fullHeight > bounds.height
        height = expanded ? fullHeight : min(bounds.height, fullHeight)
    }
}

private struct MemoExcerpt: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool
    let apply: (String) -> Void

    init(text: String, apply: @escaping (String) -> Void) {
        _text = State(initialValue: text)
        self.apply = apply
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.height < 260
            VStack(alignment: .leading, spacing: compact ? JournalStyle.Space.tight : JournalStyle.Space.medium) {
                JournalSheetHeader(title: "编辑卡片文字") { dismiss() }
                if !compact {
                    Text("修改只用于这次分享，原日记保持不变。").font(.callout).foregroundStyle(Color.quiet)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                TextEditor(text: $text)
                    .focused($focused)
                    .font(.body).foregroundStyle(Color.ink).scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .scrollDismissesKeyboard(.interactively)
                    .padding(JournalStyle.Space.small).paperSurface(focused: focused)
                    .accessibilityIdentifier("memo-card.text")
                HStack {
                    if text.prefix(181).count > 180 {
                        Button { text = String(text.prefix(180)) } label: {
                            Text("只取开头 180 字").font(JournalStyle.TypeStyle.action)
                                .padding(.horizontal, JournalStyle.Space.small)
                                .frame(minHeight: JournalStyle.actionHeight)
                        }
                        .buttonStyle(JournalActionStyle()).foregroundStyle(Color.leaf)
                    }
                    Spacer()
                    Button("完成") { apply(text); dismiss() }
                        .buttonStyle(JournalButton()).accessibilityIdentifier("memo-card.done")
                }
            }
            .padding(.horizontal, JournalStyle.sheetInset)
            .padding(.vertical, compact ? JournalStyle.Space.tight : JournalStyle.Space.regular)
        }.sheetSize(460, 360)
    }
}

enum MemoError: Error {
    case tooLong, empty, cover, render
    var message: String {
        switch self {
        case .tooLong: "全文超出单张图片的排版范围。请选择一段文字后再分享。"
        case .empty: "请添加文字或选择一张封面。"
        case .cover: "无法读取这张封面，请换一张或关闭封面。"
        case .render: "暂时无法生成图片，请切换纸张后重试。"
        }
    }
}

/// Reduce app-local links to visible text. No linked entry is looked up,
/// and a link's generated date, filename and UUID never become a caption.
enum MemoText {
    static let maxBytes = 32_768

    static func date(_ day: String) -> String? {
        guard let value = CalendarDay.date(day) else { return nil }
        return day.replacingOccurrences(of: "-", with: ".") + "   " + JournalDate.weekday(value)
    }

    static func format(_ raw: String) -> String {
        guard raw.utf8.count <= maxBytes else { return raw }
        return MarkdownPreview.blocks(redact(raw)).map { block in
            let text = String(MarkdownInline.render(block.text).characters)
            switch block.kind {
            case .code: return block.text
            case .task(let done): return (done ? "☑ " : "☐ ") + text
            case .bullet(let mark): return mark + " " + text
            case .quote: return "“" + text + "”"
            default: return text
            }
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func redact(_ raw: String) -> String {
        // The renderer rejects oversize input too. Keep the complete original
        // available for the local excerpt editor, then recheck its selection.
        guard raw.utf8.count <= maxBytes else { return raw }
        return raw
            .replacingOccurrences(of: #"\[[^\[\]\r\n]*\]\([\d-]+\.md#bj-[0-9a-fA-F-]{36}\)"#,
                                  with: "↗ 关联日记", options: .regularExpression)
            .replacingOccurrences(of: #"!\[[^\[\]\r\n]*\]\([^\)\r\n]*\)"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)[\d-]*\.md#bj-[0-9a-f-]{36}|(?:\.\./)?media/[0-9a-f-]{36}\.\w+"#,
                                  with: "↗", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?:file:/+|/(?:Users|Volumes|private|home|var)/|~/)[^\s)\]>]+"#,
                                  with: "本地文件", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct MemoArtwork {
    let pixels: CGImage
    let data: Data
    var image: Image { Image(pixels, scale: 3, label: Text("日记卡片")) }

    @MainActor static func draw(style: MemoStyle, text: String, date: String?,
                                mood: String?, cover: CGImage?) throws -> CGImage {
        guard text.utf8.count <= MemoText.maxBytes else { throw MemoError.tooLong }
        guard !text.isEmpty || cover != nil else { throw MemoError.empty }
        let card = MemoPaper(style: style, text: text, date: date, mood: mood, cover: cover)
            .environment(\.colorScheme, style == .ink ? .dark : .light)
            .environment(\.dynamicTypeSize, .medium)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = true
        renderer.proposedSize = ProposedViewSize(width: 400, height: nil)
        // Measure first. Never impose a line limit or allocate a bitmap for an
        // unbounded document. At 3×, the largest PNG is 1200 × 5760 pixels.
        var size = CGSize.zero
        renderer.render { measured, _ in size = measured }
        guard size.height > 0, size.width == 400 else { throw MemoError.render }
        guard size.height <= 1920 else { throw MemoError.tooLong }
        guard let pixels = renderer.cgImage else { throw MemoError.render }
        return pixels
    }

    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw MemoError.render }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw MemoError.render }
        return data as Data
    }
}

enum MemoStyle: String, CaseIterable {
    case hills, apricot, ink

    var title: String {
        switch self { case .hills: "山岚"; case .apricot: "杏笺"; case .ink: "夜读" }
    }

    var paper: Color {
        switch self {
        case .hills: Color(red: 0.985, green: 0.978, blue: 0.943)
        case .apricot: Color(red: 1, green: 0.966, blue: 0.9)
        case .ink: Color(red: 0.085, green: 0.175, blue: 0.20)
        }
    }

    var text: Color {
        switch self {
        case .hills: Color(red: 0.12, green: 0.22, blue: 0.17)
        case .apricot: Color(red: 0.34, green: 0.18, blue: 0.115)
        case .ink: Color(red: 0.97, green: 0.94, blue: 0.835)
        }
    }

    var accent: Color {
        switch self {
        case .hills: Color(red: 0.86, green: 0.61, blue: 0.20)
        case .apricot: Color(red: 0.82, green: 0.365, blue: 0.19)
        case .ink: Color(red: 1, green: 0.80, blue: 0.46)
        }
    }
}

private struct MemoSwatch: View {
    let style: MemoStyle
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topLeading) {
                    style.paper
                    if style == .hills {
                        Image("Landscape").resizable().scaledToFit().frame(maxHeight: .infinity, alignment: .bottom)
                    } else if style == .ink {
                        MemoSky(accent: style.accent)
                    } else {
                        Rectangle().strokeBorder(style.accent.opacity(0.55), lineWidth: 3)
                        Text("“").font(.custom("Georgia-Bold", size: 24)).foregroundStyle(style.accent)
                            .padding(.leading, 9).padding(.top, 4)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().frame(width: 30, height: 2)
                        Capsule().frame(width: 20, height: 2)
                    }
                    .foregroundStyle(style.text.opacity(0.7))
                    .padding(.leading, 10).padding(.top, style == .apricot ? 28 : 12)
                }
                .frame(height: 54).clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(3).overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(selected ? Color.leaf : .hairline, lineWidth: selected ? 2 : 1))
                Text(style.title).font(JournalStyle.TypeStyle.label).foregroundStyle(selected ? Color.leaf : .quiet)
            }.frame(maxWidth: .infinity).padding(.bottom, JournalStyle.Space.tight)
        }
        .buttonStyle(JournalActionStyle()).accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("memo-card.style.\(style.rawValue)")
    }
}

private struct MemoPaper: View {
    let style: MemoStyle
    let text: String
    let date: String?
    let mood: String?
    let cover: CGImage?

    private var short: Bool { text.count < 72 && text.lazy.filter(\.isNewline).prefix(4).count < 4 }
    private var inset: CGFloat { style == .apricot ? 47 : 36 }
    private var pointSize: CGFloat { short ? 24 : text.count > 240 ? 18 : 21 }

    // Give two short CJK clauses their natural pause instead of leaving
    // one or two characters stranded at the beginning of the next line.
    private var displayText: String {
        guard short else { return text }
        let columns = Int((400 - 2 * inset) / pointSize)
        return text.components(separatedBy: "\n").map { line in
            guard line.count > columns, let pause = line.firstIndex(of: "，") else { return line }
            let first = line[...pause], second = line[line.index(after: pause)...]
            guard (4...columns).contains(first.count), (4...columns).contains(second.count) else { return line }
            return first + "\n" + second
        }.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let cover {
                Image(decorative: cover, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: 400 - 2 * inset, maxHeight: 330)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity).padding(.top, 24)
            }
            Spacer(minLength: cover == nil ? 36 : 0)
            if !text.isEmpty {
                Text(verbatim: displayText).font(.system(size: pointSize, weight: .regular,
                                                         design: style == .ink ? .default : .serif))
                    .lineSpacing(short ? 11 : 8)
                    .multilineTextAlignment(style == .apricot && short ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: style == .apricot && short ? .center : .leading)
                    .padding(.top, cover == nil ? 0 : 24)
            }
            Spacer(minLength: style == .hills ? 114 : 74)
            signature
        }
        .foregroundStyle(style.text)
        .padding(.horizontal, inset)
        .padding(.top, style == .apricot ? 40 : 34)
        .padding(.bottom, style == .apricot ? 42 : 30)
        .frame(width: 400)
        .frame(minHeight: 460)
        .background {
            ZStack {
                style.paper
                switch style {
                case .hills:
                    Image("Landscape").resizable().scaledToFit()
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 34)
                case .apricot:
                    Rectangle().strokeBorder(style.accent.opacity(0.33), lineWidth: 16)
                    Rectangle().strokeBorder(style.accent.opacity(0.42), lineWidth: 0.75).padding(22)
                case .ink:
                    MemoSky(accent: style.accent)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if style == .apricot {
                Text("“").font(.custom("Georgia-Bold", size: 66))
                    .foregroundStyle(style.accent).frame(height: 36).offset(y: 12)
                Spacer()
            }
            VStack(alignment: style == .apricot ? .trailing : .leading, spacing: 10) {
                if let date {
                    Text(verbatim: date).font(.system(size: 13, weight: .medium, design: .rounded)).tracking(1.1)
                }
                Capsule().fill(style.accent).frame(width: 26, height: 2)
            }
            if let mood { Text(verbatim: mood).font(.system(size: 20)) }
            if style != .apricot { Spacer() }
        }.frame(minHeight: 30)
    }

    private var signature: some View {
        HStack(spacing: 8) {
            if style == .apricot { Spacer() }
            Circle().fill(style.accent).frame(width: 5, height: 5)
            Text("蕉记").font(.system(size: 12, weight: .medium, design: .serif)).tracking(2.5)
            if style == .apricot { Spacer() }
        }.foregroundStyle(style.text.opacity(0.8))
    }
}

/// Hand-drawn contours use relative coordinates so longer cards keep a
/// consistent horizon and the typography never crosses the artwork.
private struct MemoSky: View {
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let width = size.width, height = size.height
            let unit = width / 400
            let moon = CGRect(x: 318 * unit, y: 28 * unit, width: 40 * unit, height: 40 * unit)
            context.fill(Path(ellipseIn: moon), with: .color(accent))
            context.fill(Path(ellipseIn: moon.offsetBy(dx: -10 * unit, dy: -6 * unit)),
                         with: .color(MemoStyle.ink.paper))
            for (x, y, r): (CGFloat, CGFloat, CGFloat) in [(286, 59, 1.3), (312, 27, 1), (362, 74, 1.3), (269, 36, 0.8)] {
                let dot = CGRect(x: (x - r) * unit, y: (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit)
                context.fill(Path(ellipseIn: dot), with: .color(accent))
            }
            for band in 0..<9 {
                let y = height - CGFloat(64 - band * 6) * unit
                var wave = Path()
                wave.move(to: CGPoint(x: 0, y: y + 52 * unit))
                wave.addCurve(to: CGPoint(x: width, y: y - 8 * unit),
                              control1: CGPoint(x: width * 0.53, y: y + CGFloat(68 - band * 3) * unit),
                              control2: CGPoint(x: width * 0.52, y: y - 45 * unit))
                context.stroke(wave, with: .color(accent.opacity(0.48 - Double(band) * 0.035)), lineWidth: unit)
            }
        }
    }
}
