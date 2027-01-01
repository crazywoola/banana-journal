import SwiftUI
import JournalCore

private extension SketchDrawing.Ink {
    var color: Color {
        switch self {
        case .ink: .ink
        case .leaf: .leaf
        case .honey: .honey
        case .quiet: .quiet
        }
    }

    var name: String {
        switch self {
        case .ink: "墨色"
        case .leaf: "叶绿"
        case .honey: "蜜黄"
        case .quiet: "石灰"
        }
    }
}

@MainActor @Observable
final class SketchSession {
    enum Tool: String, CaseIterable {
        case pen, marker, eraser
        var icon: String {
            switch self {
            case .pen: "pencil.tip"
            case .marker: "highlighter"
            case .eraser: "eraser"
            }
        }
        var name: String {
            switch self {
            case .pen: "钢笔"
            case .marker: "荧光笔"
            case .eraser: "整笔擦除"
            }
        }
    }

    var drawing = SketchDrawing()
    var ink = SketchDrawing.Ink.leaf
    var tool = Tool.pen
    var widthIndex = 1
    private(set) var saving = false

    var width: CGFloat {
        switch tool {
        case .pen: [1.5, 3, 6][widthIndex]
        case .marker: [8, 16, 28][widthIndex]
        case .eraser: [10, 20, 34][widthIndex]
        }
    }

    func canSave(in book: Notebook) -> Bool {
        !drawing.isEmpty && !saving && !book.resettingWorkspace && !book.readOnly &&
        !book.savingBatch && !book.importing && book.mediaImports == 0 && book.editing == nil
    }

    func save(in book: Notebook, scheme: ColorScheme) {
        guard canSave(in: book) else { return }
        let size = drawing.size
        // Only the original ink and paper go into the PNG. Exclude guide dots,
        // binding, empty-state illustration and controls. Cap the longer edge.
        // Integer pixel bounds keep a fractional final row from going black
        // when ImageRenderer flattens the opaque background.
        let scale = 2048 / max(size.width, size.height)
        let page = SketchInk(drawing: drawing)
            .frame(width: max(1, (size.width * scale).rounded()),
                   height: max(1, (size.height * scale).rounded()))
            .background(Color.paper).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: page)
        renderer.isOpaque = true
        guard let pixels = renderer.cgImage else {
            book.problem = "画笺暂时无法生成图片，请重试。"
            return
        }
        let workspace = book.workspaceID
        let folder = book.mediaFolder
        saving = true
        book.mediaImports += 1
        Task { @MainActor in
            defer { saving = false }
            let media: JournalMedia
            do {
                defer { book.mediaImports -= 1 }
                media = try await Self.store(pixels, in: folder)
            } catch {
                if workspace == book.workspaceID { book.problem = "画笺未能保存，请检查本机可用空间后重试。" }
                return
            }
            // quickPost creates a separate entry and leaves both drafts intact.
            guard workspace == book.workspaceID, !book.resettingWorkspace,
                  book.quickPost(text: "", mood: nil, media: [media]) else {
                try? media.discard(in: folder)
                if workspace == book.workspaceID, book.problem == nil { book.problem = "画笺未能写入日记，请稍后再试。" }
                return
            }
            drawing = SketchDrawing()
            tool = .pen
            book.message = "画笺已存入今天的日记"
        }
    }

    private nonisolated static func store(_ pixels: CGImage, in folder: URL) async throws -> JournalMedia {
        let temp = URL.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        try MemoArtwork.png(pixels).write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        return try JournalMedia.importFile(temp, into: folder)
    }
}

struct JournalSketch: View {
    @Environment(Notebook.self) private var book
    @Environment(\.colorScheme) private var scheme
    @Bindable var sketch: SketchSession
    @State private var clearing = false
    @State private var pending: SketchDrag?
    @GestureState private var touching = false

    #if os(macOS)
    private let target: CGFloat = 36
    #else
    private let target: CGFloat = 44
    #endif

    var body: some View {
        GeometryReader { frame in
            let width = frame.size.width
            let landscape = frame.size.height < 290 && width >= 16 * target + 44
            VStack(spacing: JournalStyle.Space.small) {
                HStack(spacing: 0) {
                    edits
                    Spacer(minLength: 0)
                    if landscape {
                        tools
                    } else if width > 400 {
                        Text(JournalDate.heading(Date()) + "   ·   " + JournalDate.weekday(Date()))
                            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                    }
                    Spacer(minLength: 0)
                    saveButton
                }
                paper
                if !landscape {
                    if width >= 10 * target + 56 {
                        tools
                    } else {
                        VStack(spacing: JournalStyle.Space.tight) {
                            HStack(spacing: 0) { pens; Spacer(minLength: 0); widths }
                            colors
                        }
                    }
                }
            }
            .padding(.bottom, JournalStyle.Space.small)
            .frame(width: frame.size.width, height: frame.size.height)
            .disabled(sketch.saving)
        }
        .onChange(of: touching) { _, down in if !down { pending = nil } }
        .onDisappear { pending = nil }
    }

    private var edits: some View {
        HStack(spacing: 0) {
            control("arrow.uturn.backward", "撤销", "undo") { sketch.drawing.undo() }
                .disabled(!sketch.drawing.canUndo)
            control("arrow.uturn.forward", "重做", "redo") { sketch.drawing.redo() }
                .disabled(!sketch.drawing.canRedo)
            control(JournalIcon.trash, "清空画笺", "clear") { clearing = true }
                .disabled(!sketch.drawing.canUndo && !sketch.drawing.canRedo)
                .confirmationDialog("清空这张画笺？", isPresented: $clearing, titleVisibility: .visible) {
                    Button("清空画笺", role: .destructive) {
                        sketch.drawing = SketchDrawing()
                        sketch.tool = .pen
                    }
                    Button("取消", role: .cancel) {}
                } message: { Text("未保存的笔迹将被清除，已存入日记的图片不受影响。") }
        }.disabled(touching)
    }

    private var saveButton: some View {
        Button {
            sketch.save(in: book, scheme: scheme)
        } label: {
            Text("存入日记").fixedSize().opacity(sketch.saving ? 0 : 1)
                .overlay { if sketch.saving { ProgressView().controlSize(.small) } }
        }
        .buttonStyle(JournalButton())
        .disabled(touching || !sketch.canSave(in: book))
        .accessibilityIdentifier("sketch.save")
        .help("保存为今天的一条图片日记")
    }

    private var tools: some View {
        HStack(spacing: JournalStyle.Space.small) {
            pens
            separator
            colors
            separator
            widths
        }.disabled(touching)
    }

    private var separator: some View {
        Rectangle().fill(Color.hairline).frame(width: 1, height: 20)
    }

    private var pens: some View {
        HStack(spacing: 0) {
            ForEach(SketchSession.Tool.allCases, id: \.self) { option in
                control(option.icon, option.name, option.rawValue, active: sketch.tool == option) {
                    sketch.tool = option
                }
            }
        }
    }

    private func control(_ icon: String, _ name: String, _ id: String, active: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? Color.leaf : .quiet)
                .frame(width: target, height: target)
        }
        .buttonStyle(JournalActionStyle(selected: active))
        .help(name).accessibilityLabel(name).accessibilityIdentifier("sketch." + id)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var colors: some View {
        HStack(spacing: 0) {
            ForEach(SketchDrawing.Ink.allCases, id: \.self) { ink in
                let selected = ink == sketch.ink && sketch.tool != .eraser
                Button {
                    sketch.ink = ink
                    if sketch.tool == .eraser { sketch.tool = .pen }
                } label: {
                    SketchPencil(color: ink.color, selected: selected)
                        .frame(width: target, height: target)
                }
                .buttonStyle(JournalActionStyle())
                .help(ink.name).accessibilityLabel(ink.name)
                .accessibilityIdentifier("sketch.color." + ink.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var widths: some View {
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                let selected = sketch.widthIndex == index
                let name = ["细", "中", "粗"][index]
                Button { sketch.widthIndex = index } label: {
                    Path { path in
                        path.move(to: CGPoint(x: 1, y: 10))
                        path.addCurve(to: CGPoint(x: 21, y: 4), control1: CGPoint(x: 8, y: -4),
                                      control2: CGPoint(x: 14, y: 18))
                    }.stroke(selected ? Color.leaf : .quiet,
                             style: StrokeStyle(lineWidth: [1.5, 3, 6][index], lineCap: .round))
                        .frame(width: 22, height: 14)
                        .frame(width: target, height: target)
                }
                .buttonStyle(JournalActionStyle(selected: selected))
                .accessibilityLabel(name + "笔画").help(name + "笔画")
                .accessibilityIdentifier("sketch.width.\(index)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var paper: some View {
        GeometryReader { space in
            let room = CGSize(width: max(1, space.size.width), height: max(1, space.size.height - 16))
            let sheet = sketch.drawing.fitted(in: room)
            VStack(spacing: 0) {
                WireBinding().frame(height: 16).accessibilityHidden(true)
                ZStack {
                    GuideDots().accessibilityHidden(true)
                    if sketch.drawing.isEmpty && pending == nil {
                        VStack(spacing: JournalStyle.Space.small) {
                            Image(systemName: "scribble.variable").font(.system(size: 35, weight: .light))
                                .foregroundStyle(Color.leaf)
                            Text("随手画几笔").font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet)
                        }.accessibilityHidden(true)
                    }
                    SketchInk(drawing: sketch.drawing, pending: pending)
                }
                .frame(width: sheet.width, height: sheet.height)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore).accessibilityLabel("画布")
                .accessibilityValue("共 \(sketch.drawing.strokes.count) 笔")
                .accessibilityIdentifier("sketch.canvas")
                .highPriorityGesture(draw(in: sheet), including: sketch.saving ? .none : .all)
            }
            .frame(width: sheet.width)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
            .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
            .overlay { RoundedRectangle(cornerRadius: JournalStyle.Radius.card).strokeBorder(Color.hairline) }
            .shadow(color: Color.softShadow, radius: 5, y: 3)
            .frame(width: space.size.width, height: space.size.height)
        }
    }

    private func draw(in sheet: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                guard !sketch.saving else { return }
                if pending == nil {
                    pending = SketchDrag(start: value.startLocation, sheet: sheet, session: sketch)
                }
                pending?.move(to: value.location, drawing: sketch.drawing)
            }
            .onEnded { value in
                guard var stroke = pending, !sketch.saving else { return }
                stroke.move(to: value.location, drawing: sketch.drawing)
                if stroke.erasing {
                    sketch.drawing.erase(stroke.erased)
                } else {
                    sketch.drawing.add(stroke.line, in: stroke.size)
                }
                pending = nil
            }
    }
}

private struct SketchDrag {
    let size: CGSize
    let scale: CGFloat
    let ink: SketchDrawing.Ink
    let width: CGFloat
    let marker: Bool
    let erasing: Bool
    var erased = IndexSet()
    var cursor: CGPoint
    private var path: Path

    @MainActor init(start: CGPoint, sheet: CGSize, session: SketchSession) {
        size = session.drawing.size == .zero ? sheet : session.drawing.size
        scale = size.width / sheet.width
        width = session.width * scale
        ink = session.ink
        marker = session.tool == .marker
        erasing = session.tool == .eraser
        cursor = CGPoint(x: start.x * scale, y: start.y * scale)
        path = Path()
        path.move(to: cursor)
        // A single tap leaves a dot, even without a drag event.
        path.addLine(to: CGPoint(x: cursor.x + 0.01, y: cursor.y))
    }

    mutating func move(to point: CGPoint, drawing: SketchDrawing) {
        let next = CGPoint(x: point.x * scale, y: point.y * scale)
        if erasing {
            erased.formUnion(drawing.hitTest(from: cursor, to: next, radius: width / 2))
        } else if next != cursor {
            let middle = CGPoint(x: (cursor.x + next.x) / 2, y: (cursor.y + next.y) / 2)
            path.addQuadCurve(to: middle, control: cursor)
        }
        cursor = next
    }

    var line: SketchDrawing.Stroke {
        var finished = path
        finished.addLine(to: cursor)
        return .init(path: finished.cgPath, width: width, ink: ink, marker: marker)
    }
}

private struct SketchInk: View {
    let drawing: SketchDrawing
    var pending: SketchDrag?

    var body: some View {
        Canvas { context, size in
            let scale = drawing.size.width > 0 ? size.width / drawing.size.width : 1
            context.scaleBy(x: scale, y: scale)
            func paint(_ stroke: SketchDrawing.Stroke) {
                let color = stroke.ink.color.opacity(stroke.marker ? 0.42 : 1)
                context.stroke(Path(stroke.path), with: .color(color),
                               style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
            }
            for (index, stroke) in drawing.strokes.enumerated() where pending?.erased.contains(index) != true {
                paint(stroke)
            }
            if let pending {
                if pending.erasing {
                    let rect = CGRect(origin: pending.cursor, size: .zero)
                        .insetBy(dx: -pending.width / 2, dy: -pending.width / 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(.quiet), lineWidth: 1 / scale)
                } else {
                    paint(pending.line)
                }
            }
        }
    }
}

private struct WireBinding: View {
    var body: some View {
        Canvas { context, size in
            let count = max(1, Int((size.width - 28) / 28))
            for i in 0..<count {
                let x = (size.width + CGFloat(i * 2 + 1 - count) * 28) / 2
                let hole = CGRect(x: x - 3, y: 6, width: 6, height: 6)
                context.fill(Path(ellipseIn: hole), with: .color(.hairline))
                let wire = CGRect(x: x - 1.5, y: -2, width: 3, height: 12)
                context.fill(Path(roundedRect: wire, cornerRadius: 1.5), with: .color(.quiet.opacity(0.72)))
            }
        }
    }
}

private struct GuideDots: View {
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for x in stride(from: size.width / 2 - floor(size.width / 36) * 18, to: size.width, by: 18) {
                for y in stride(from: 10, to: size.height, by: 18) {
                    dots.addEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                }
            }
            context.fill(dots, with: .color(Color.hint.opacity(0.24)))
        }
    }
}

private struct SketchPencil: View {
    let color: Color
    let selected: Bool

    var body: some View {
        Canvas { context, size in
            let x = size.width / 2
            let y = selected ? 3.0 : 8.0
            let base = size.height - 3
            var tip = Path()
            tip.move(to: CGPoint(x: x, y: y))
            tip.addLine(to: CGPoint(x: x - 7, y: y + 13))
            tip.addLine(to: CGPoint(x: x + 7, y: y + 13))
            tip.closeSubpath()
            context.fill(tip, with: .color(.honey.opacity(0.44)))
            var lead = Path()
            lead.move(to: CGPoint(x: x, y: y))
            lead.addLine(to: CGPoint(x: x - 2.7, y: y + 5))
            lead.addLine(to: CGPoint(x: x + 2.7, y: y + 5))
            lead.closeSubpath()
            context.fill(lead, with: .color(color))
            let shaft = CGRect(x: x - 7, y: y + 12, width: 14, height: base - y - 12)
            context.fill(Path(roundedRect: shaft, cornerRadius: 2), with: .color(color))
            context.fill(Path(CGRect(x: x - 4, y: shaft.minY, width: 3, height: shaft.height)),
                         with: .color(.paper.opacity(0.26)))
            if selected {
                context.stroke(Path(roundedRect: CGRect(x: x - 15, y: 0.75, width: 30,
                                                        height: size.height - 1.5), cornerRadius: 8),
                               with: .color(.leaf), lineWidth: 1.5)
            }
        }
    }
}
