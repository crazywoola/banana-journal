import SwiftUI
import JournalCore

struct TopicGraphView: View {
    let entries: [JournalEntry]
    let revision: Int
    @Binding var graphCenter: String?
    let onSelect: (String) -> Void

    private struct Selection: Equatable {
        var revision: Int
        var center: String?
    }

    @State private var graph: TopicGraph?
    @State private var indexedRevision: Int?
    @State private var focus: TopicGraph.Focus?
    @State private var query = ""
    @State private var browsing = false
    @State private var reading: JournalReference?
    private struct Review: Identifiable {
        let id: String
        let entries: [JournalEntry]
    }
    @State private var review: Review?
    @State private var organizing: JournalEntry?
    @FocusState private var searching: Bool
    private var center: String? { focus?.neighborhood.nodes.first?.id }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showList: Bool {
        #if os(iOS)
        browsing || !term.isEmpty || searching
        #else
        browsing || !term.isEmpty
        #endif
    }

    var body: some View {
        GeometryReader { viewport in
            if let graph, let focus {
                if graph.topics.isEmpty {
                    empty
                } else if viewport.size.width >= JournalStyle.topicSplit && viewport.size.height >= 310 {
                    HStack(alignment: .top, spacing: JournalStyle.sheetInset) {
                        diagram(focus)
                        column(graph, focus: focus, stacked: false, height: viewport.size.height)
                            .frame(width: min(352, max(264, viewport.size.width * 0.35)))
                    }
                } else {
                    column(graph, focus: focus, stacked: true, height: viewport.size.height)
                }
            } else {
                ProgressView("正在整理主题…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(Color.leaf)
        .sheet(item: $review) { InsightPanel(entries: $0.entries, focus: $0.id) }
        .sheet(item: $reading) { EntryReferenceReader(reference: $0) }
        .sheet(item: $organizing) { LongRecordPanel(entry: $0) }
        .task(id: Selection(revision: revision, center: graphCenter)) {
            let cached = indexedRevision == revision ? graph : nil
            let work = Task.detached(priority: .userInitiated) { [entries, graphCenter] in
                let index = cached ?? TopicGraph(entries: entries)
                try Task.checkCancellation()
                let name = graphCenter.flatMap { topic in index.topics.contains { $0.id == topic } ? topic : nil }
                return (index, try index.focus(around: name))
            }
            let result = await withTaskCancellationHandler {
                try? await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled, let result else { return }
            graph = result.0
            indexedRevision = revision
            focus = result.1
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: JournalIcon.graph)
                .font(.system(size: 30)).foregroundStyle(Color.leaf)
                .frame(width: 74, height: 74).background(Color.selection, in: Circle())
            Text("还没有主题").font(.title3.bold())
            Text(verbatim: "试着写下「[[散步]] 让 #周末 慢下来」。\n同一条记录里的主题会在这里连成图。")
                .font(JournalStyle.TypeStyle.body).lineSpacing(5)
                .foregroundStyle(Color.quiet).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func column(_ graph: TopicGraph, focus: TopicGraph.Focus, stacked: Bool, height: CGFloat) -> some View {
        VStack(spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.small) {
                JournalSearchField(title: "搜索主题", text: $query, focused: $searching)
                Button {
                    if showList { clearSearch() } else { browsing = true }
                } label: {
                    Text(showList ? "返回" : "全部主题")
                        .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small).frame(minHeight: JournalStyle.actionHeight)
                }
                .buttonStyle(JournalActionStyle()).fixedSize()
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("top")
                        if showList {
                            rows(term.isEmpty ? graph.topics : graph.topics.filter { $0.id.localizedStandardContains(term) })
                        } else {
                            if stacked {
                                diagram(focus)
                                    .frame(height: min(400, max(262, height * 0.46)))
                                    .padding(.bottom, JournalStyle.Space.regular)
                            }
                            evidence(focus)
                        }
                    }
                    .padding(.trailing, JournalStyle.Space.tight)
                    .journalScrollContent()
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: term) { scroll.scrollTo("top", anchor: .top) }
                .onChange(of: showList) { scroll.scrollTo("top", anchor: .top) }
                .onChange(of: center) { scroll.scrollTo("top", anchor: .top) }
            }
        }
    }

    @ViewBuilder private func evidence(_ focus: TopicGraph.Focus) -> some View {
        HStack(spacing: JournalStyle.Space.small) {
            Text("关联记录").font(JournalStyle.TypeStyle.section).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !focus.entries.isEmpty, let center {
                Button { review = Review(id: center, entries: focus.entries) } label: {
                    Label("AI 洞察", systemImage: JournalIcon.insights)
                }
                .buttonStyle(JournalButton()).fixedSize()
                .accessibilityIdentifier("graph.insights")
                .accessibilityHint("先查看选中的 \(focus.entries.count) 条记录，确认后才会发送")
            }
        }
        .padding(.bottom, JournalStyle.Space.small)
        if !focus.entries.isEmpty {
            Text("本机选出 \(focus.entries.count) 条，发送前可调整。")
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .padding(.bottom, JournalStyle.Space.small)
            ForEach(focus.entries) { item in
                source(item, reasons: focus.reasons[item.id] ?? [])
            }
        } else if focus.longEntry == nil {
            Text("还没有适合分析的正文。可查看这个主题的全部记录，或换个主题。")
                .font(JournalStyle.TypeStyle.body).foregroundStyle(Color.quiet).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let long = focus.longEntry {
            Button { organizing = long } label: {
                VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                    HStack {
                        Label("AI 整理长记录", systemImage: JournalIcon.organizeAI)
                            .font(JournalStyle.TypeStyle.action).foregroundStyle(Color.leaf)
                        Spacer()
                        Image(systemName: JournalIcon.forward).font(.caption).foregroundStyle(Color.quiet)
                    }
                    Text(verbatim: long.day + "  ·  " + TopicGraph.excerpt(long.text))
                        .font(JournalStyle.TypeStyle.body).lineLimit(2).multilineTextAlignment(.leading)
                    Text("单独整理，不随洞察发送").font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                }.padding(JournalStyle.Space.medium)
            }
            .buttonStyle(JournalActionStyle(selected: true, radius: JournalStyle.Radius.button))
            .padding(.top, JournalStyle.Space.medium)
        }
    }

    private func source(_ item: JournalEntry, reasons: [String]) -> some View {
        Button { reading = JournalReference(item.id) } label: {
            VStack(alignment: .leading, spacing: JournalStyle.Space.small) {
                HStack(spacing: JournalStyle.Space.small) {
                    Text(verbatim: item.day).monospacedDigit().fixedSize()
                    if let name = reasons.first {
                        Text(verbatim: "·  " + name).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.leaf)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: JournalIcon.viewRecords).font(.caption)
                }.font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                Text(verbatim: TopicGraph.excerpt(item.text))
                    .font(JournalStyle.TypeStyle.body).lineSpacing(3).lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(JournalStyle.Space.medium)
        }
        .buttonStyle(JournalActionStyle(radius: JournalStyle.Radius.row))
        .accessibilityHint("查看原文").help("查看原文")
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 1).padding(.horizontal, JournalStyle.Space.medium) }
    }

    private func rows(_ topics: [TopicGraph.Topic]) -> some View {
        LazyVStack(spacing: JournalStyle.Space.tight) {
            if topics.isEmpty {
                Text("没有匹配的主题").font(.callout).foregroundStyle(Color.quiet).padding()
            }
            ForEach(topics) { topic in
                let active = center == topic.id
                Button { recenter(topic.id) } label: {
                    HStack(spacing: JournalStyle.Space.medium) {
                        Image(systemName: active ? JournalIcon.center : JournalIcon.neighbor)
                            .foregroundStyle(active ? Color.leaf : .quiet)
                        Text(verbatim: topic.id).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(topic.count)").font(JournalStyle.TypeStyle.label)
                            .monospacedDigit().foregroundStyle(Color.quiet)
                    }
                    .font(JournalStyle.TypeStyle.body)
                    .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: 44)
                }
                .buttonStyle(JournalActionStyle(selected: active))
                .accessibilityLabel("以\(topic.id)为中心")
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(topic.id)
            }
        }
    }

    private func diagram(_ focus: TopicGraph.Focus) -> some View {
        let model = focus.neighborhood
        return VStack(spacing: 0) {
            TopicDiagram(model: model, matches: focus.matches, select: onSelect, focus: recenter)
            Rectangle().fill(Color.hairline).frame(height: 1)
            if let topic = model.nodes.first {
                Button { onSelect(topic.id) } label: {
                    HStack(spacing: JournalStyle.Space.small) {
                        Image(systemName: JournalIcon.center).foregroundStyle(Color.leaf)
                        Text(verbatim: topic.id)
                            .font(JournalStyle.TypeStyle.action).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("查看 \(topic.count) 条记录")
                            .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf).fixedSize()
                        Image(systemName: JournalIcon.viewRecords).font(.caption).foregroundStyle(Color.leaf)
                    }
                    .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: 46)
                }
                .buttonStyle(JournalActionStyle()).help(topic.id)
                .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
            }
        }
        .paperSurface(radius: JournalStyle.Radius.card)
        .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.card, style: .continuous))
    }

    private func clearSearch() {
        query = ""
        searching = false
        browsing = false
    }

    private func recenter(_ topic: String) {
        graphCenter = topic
        clearSearch()
    }
}

private struct TopicDiagram: View {
    let model: TopicGraph.Neighborhood
    let matches: [String: Int]
    let select: (String) -> Void
    let focus: (String) -> Void
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let layout = TopicLayout(size: size, count: model.nodes.count)
            let nodes = Array(model.nodes.prefix(layout.points.count))
            let edges = model.edges.filter { $0.to < nodes.count }
            let peak = edges.map(\.count).max() ?? 1
            let highlighted = enabled ? nodes.firstIndex { $0.id == hovered } : nil
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var dots = Path()
                    for y in stride(from: 9.0, to: size.height, by: 19.0) {
                        for x in stride(from: 9.0, to: size.width, by: 19.0) {
                            dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                        }
                    }
                    context.fill(dots, with: .color(Color.hint.opacity(0.19)))
                    for edge in edges {
                        let a = layout.points[edge.from], b = layout.points[edge.to]
                        let primary = edge.from == 0
                        let relevant = highlighted == nil || highlighted == edge.from || highlighted == edge.to
                        var line = Path()
                        line.move(to: a)
                        let control = CGPoint(x: (a.x + b.x) / 2 + (b.y - a.y) * 0.09,
                                              y: (a.y + b.y) / 2 - (b.x - a.x) * 0.09)
                        line.addQuadCurve(to: b, control: control)
                        let strength = CGFloat(edge.count) / CGFloat(peak)
                        let alpha = relevant ? (primary ? 0.54 : 0.25) : 0.08
                        context.stroke(line, with: .color(Color.leaf.opacity(alpha)),
                                       lineWidth: primary ? 1.1 + strength * 1.8 : 0.8 + strength)
                    }
                }
                ForEach(nodes.indices, id: \.self) { index in
                    let topic = nodes[index]
                    Button { if index == 0 { select(topic.id) } else { focus(topic.id) } } label: {
                        if index == 0 {
                            centerNode(topic, size: layout.diameter)
                        } else {
                            satellite(topic, width: layout.nodeWidth)
                        }
                    }
                    .buttonStyle(.plain)
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: highlighted == index)
                    .onHover { inside in
                        if inside { hovered = topic.id }
                        else if hovered == topic.id { hovered = nil }
                    }
                    .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
                    .accessibilityHint(index == 0 ? "查看相关记录" : "以此主题为中心")
                    .help("\(topic.id) · \(topic.count) 条记录")
                    .contextMenu {
                        if index != 0 {
                            Button("以此主题为中心", systemImage: JournalIcon.center) { focus(topic.id) }
                        }
                        Button("查看相关记录", systemImage: JournalIcon.file) { select(topic.id) }
                    }
                    .position(layout.points[index])
                }
                if size.height > 290 || (nodes.count == 1 && size.height > 180) {
                    Text(nodes.count == 1 ? "还没有明显关联的主题。" : "点周围的主题，查看它的关联。")
                        .font(.system(size: 12)).foregroundStyle(Color.quiet)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, JournalStyle.Space.medium)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, JournalStyle.Space.medium).allowsHitTesting(false)
                }
            }
        }
    }

    private func centerNode(_ topic: TopicGraph.Topic, size: CGFloat) -> some View {
        VStack(spacing: 3) {
            Text(verbatim: topic.id)
                .font(.system(size: size > 92 ? 18 : 15, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.85)
            Text("\(topic.count) 条")
                .font(.system(size: size > 92 ? 13 : 12, weight: .medium, design: .rounded))
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.onPine)
        .padding(.horizontal, 9)
        .frame(width: size, height: size)
        .background(Color.pine, in: Circle())
        .overlay(Circle().strokeBorder(Color.honey, lineWidth: enabled && hovered == topic.id ? 3 : 2))
        .background(Circle().fill(Color.selection).padding(-7))
        .contentShape(Circle())
    }

    private func satellite(_ topic: TopicGraph.Topic, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: topic.id)
                .font(.system(size: width > 98 ? 15 : 13, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
            Text("共同 \(matches[topic.id] ?? 0) 条")
                .font(.system(size: 12, design: .rounded)).foregroundStyle(Color.quiet)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: min(width, 64), maxWidth: width, minHeight: 48)
        .background(enabled && hovered == topic.id ? Color.selection : Color.paper,
                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.card)
            .strokeBorder(Color.leaf.opacity(enabled && hovered == topic.id ? 0.6 : 0.23)))
        .shadow(color: Color.ink.opacity(0.06), radius: 4, y: 2)
        .contentShape(Rectangle())
    }
}

/// Diagonal anchors keep four long labels clear of the center, even on a phone.
private struct TopicLayout {
    let nodeWidth: CGFloat
    let diameter: CGFloat
    let points: [CGPoint]

    init(size: CGSize, count: Int) {
        let width = size.width, height = size.height - (size.height > 290 ? 28 : 0)
        nodeWidth = max(66, min(width * 0.38, 152))
        diameter = max(64, min(124, width * 0.29, height * 0.35))
        let center = CGPoint(x: width / 2, y: height / 2)
        let inset = max(nodeWidth / 2 + 10, width * 0.21)
        let top = max(34, height * 0.19)
        let left = CGPoint(x: inset, y: top)
        let right = CGPoint(x: width - inset, y: top)
        let bottomLeft = CGPoint(x: inset, y: height - top)
        let bottomRight = CGPoint(x: width - inset, y: height - top)
        switch count {
        case 0: points = []
        case 1: points = [center]
        case 2: points = [CGPoint(x: width * 0.31, y: height * 0.60),
                          CGPoint(x: width - inset, y: height * 0.34)]
        case 3: points = [center, left, bottomRight]
        case 4:
            // Reserve a visible connector below the center halo in a short window.
            let y = min(center.y, height - top - diameter / 2 - 52)
            points = [CGPoint(x: center.x, y: y), left, right, CGPoint(x: center.x, y: height - top)]
        default: points = [center, left, bottomRight, right, bottomLeft]
        }
    }
}
