import SwiftUI
import JournalCore

/// Kept by the journal window while a topic's records are open. Never persist
/// topic names in settings or mix history between workspaces.
@Observable final class GraphTrail {
    private(set) var back: [String] = []
    private(set) var forward: [String] = []

    func clear() {
        back.removeAll()
        forward.removeAll()
    }

    func visit(from current: String) {
        if back.count == 32 { back.removeFirst() }
        back.append(current)
        forward.removeAll()
    }

    func step(from current: String, backwards: Bool) -> String? {
        if backwards {
            guard let name = back.popLast() else { return nil }
            while back.last == name { back.removeLast() }
            forward.append(current)
            return name
        }
        guard let name = forward.popLast() else { return nil }
        while forward.last == name { forward.removeLast() }
        back.append(current)
        return name
    }

    func prune(_ topics: [TopicGraph.Topic], center: String?) {
        guard !back.isEmpty || !forward.isEmpty else { return }
        let missing = Set(back + forward).subtracting(topics.lazy.map(\.id))
        back.removeAll(where: missing.contains)
        forward.removeAll(where: missing.contains)
        // Deleting B in an A → B → A path must not leave a no-op step.
        while let last = back.last, last == center { back.removeLast() }
        while let last = forward.last, last == center { forward.removeLast() }
    }
}

struct TopicGraphView: View {
    let entries: [JournalEntry]
    let revision: Int
    @Binding var graphCenter: String?
    let onSelect: (String) -> Void

    private struct Selection: Equatable {
        var revision: Int
        var center: String?
    }

    @Environment(GraphTrail.self) private var trail
    @State private var graph: TopicGraph?
    @State private var displayed: Selection?
    @State private var focus: TopicGraph.Focus?
    @State private var query = ""
    @State private var browsing = false
    @State private var hoveredTopic: String?
    @State private var hoveredSource: UUID?
    @State private var reading: JournalReference?
    private struct Review: Identifiable {
        let id: String
        let entries: [JournalEntry]
    }
    @State private var review: Review?
    @State private var organizing: JournalEntry?
    @FocusState private var searching: Bool
    private var selection: Selection { Selection(revision: revision, center: graphCenter) }
    private var center: String? { focus?.neighborhood.nodes.first?.id }
    private var term: String {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[[") {
            text.removeFirst(2)
            if text.hasSuffix("]]") { text.removeLast(2) }
        } else if text.first == "#" || text.first == "＃" {
            text.removeFirst()
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
    private var showList: Bool {
        #if os(iOS)
        browsing || !query.isEmpty || searching
        #else
        browsing || !query.isEmpty
        #endif
    }

    var body: some View {
        GeometryReader { viewport in
            if let graph, let focus {
                if graph.topics.isEmpty {
                    ScrollView {
                        JournalPageEmpty(title: "还没有主题", detail: "在同一条记录里写下「[[散步]]」和「#周末」，就能在这里看到它们的关联。",
                                         icon: JournalIcon.graph)
                            .frame(minHeight: viewport.size.height)
                            .journalScrollContent()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else if viewport.size.width >= JournalStyle.topicSplit && viewport.size.height >= 310 {
                    HStack(alignment: .top, spacing: JournalStyle.sheetInset) {
                        diagram(focus)
                        column(graph, focus: focus, stacked: false, height: viewport.size.height)
                            .frame(width: min(368, max(272, viewport.size.width * 0.37)))
                    }
                } else {
                    column(graph, focus: focus, stacked: true, height: viewport.size.height)
                }
            } else {
                ProgressView("正在整理主题…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .disabled(displayed != selection)
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(Color.leaf)
        .sheet(item: $review) { InsightPanel(entries: $0.entries, focus: $0.id) }
        .sheet(item: $reading) { EntryReferenceReader(reference: $0) }
        .sheet(item: $organizing) { LongRecordPanel(entry: $0) }
        .task(id: selection) {
            let request = selection
            let cached = displayed?.revision == revision ? graph : nil
            let work = Task.detached(priority: .userInitiated) { [entries, graphCenter] in
                let index = cached ?? TopicGraph(entries: entries)
                try Task.checkCancellation()
                let next = try index.focus(around: graphCenter)
                let missing = graphCenter != nil && next.neighborhood.nodes.isEmpty
                return (graph: index, focus: missing ? try index.focus() : next, missing: missing)
            }
            let result = await withTaskCancellationHandler {
                try? await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled, let result, request == selection else { return }
            if result.missing || result.graph.topics.isEmpty {
                trail.clear()
                graphCenter = nil
            } else if cached == nil {
                trail.prune(result.graph.topics, center: result.focus.neighborhood.nodes.first?.id)
            }
            graph = result.graph
            displayed = selection
            focus = result.focus
        }
    }

    private func column(_ graph: TopicGraph, focus: TopicGraph.Focus, stacked: Bool, height: CGFloat) -> some View {
        VStack(spacing: JournalStyle.Space.medium) {
            HStack(spacing: JournalStyle.Space.small) {
                JournalSearchField(title: "搜索主题", text: $query, focused: $searching)
                Button {
                    if showList { clearSearch() } else { browsing = true }
                } label: {
                    Text(showList ? "取消" : "全部主题")
                        .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.leaf)
                        .frame(minWidth: 72, minHeight: JournalStyle.fieldHeight)
                }
                .buttonStyle(JournalActionStyle()).fixedSize()
            }
            if showList {
                GraphTopicList(topics: graph.topics, revision: displayed?.revision ?? revision,
                               center: center, term: term, select: recenter) {
                    query = ""
                    searching = false
                    browsing = true
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if stacked {
                            diagram(focus)
                                .frame(height: min(400, max(282, height * 0.47)))
                                .padding(.bottom, JournalStyle.Space.regular)
                        }
                        evidence(focus)
                    }
                    .padding(.trailing, stacked ? 0 : JournalStyle.Space.tight)
                    .journalScrollContent()
                }
                .id(center)
                .onDisappear { hoveredSource = nil }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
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
            Text("本机选出 \(focus.entries.count) 条，确认后才会发送。")
                .font(JournalStyle.TypeStyle.label).foregroundStyle(Color.quiet)
                .padding(.bottom, JournalStyle.Space.small)
            ForEach(focus.entries) { item in
                source(item, reasons: focus.reasons[item.id] ?? [])
                if item.id != focus.entries.last?.id {
                    Color.hairline.frame(height: 1).padding(.horizontal, JournalStyle.Space.medium)
                }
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
            .buttonStyle(JournalActionStyle(radius: JournalStyle.Radius.button))
            .paperSurface(radius: JournalStyle.Radius.button)
            .contextMenu {
                Button("查看原文", systemImage: JournalIcon.file) { reading = JournalReference(long.id) }
            }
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
        .buttonStyle(JournalActionStyle(selected: hoveredTopic.map(reasons.contains) ?? false,
                                        radius: JournalStyle.Radius.row))
        .onHover { inside in
            if inside { hoveredSource = item.id }
            else if hoveredSource == item.id { hoveredSource = nil }
        }
        .contextMenu {
            Button("查看原文", systemImage: JournalIcon.file) { reading = JournalReference(item.id) }
            ForEach(reasons, id: \.self) { name in
                Button("以「\(name)」为中心", systemImage: JournalIcon.center) { recenter(name) }
            }
        }
        .accessibilityHint("查看原文").help("查看原文")
    }

    private func diagram(_ focus: TopicGraph.Focus) -> some View {
        let model = focus.neighborhood
        let linked = hoveredSource.flatMap { focus.reasons[$0]?.first }
        return VStack(spacing: 0) {
            TopicDiagram(model: model, matches: focus.matches, select: onSelect, focus: recenter,
                         hovered: $hoveredTopic, linked: linked)
            if let topic = model.nodes.first {
                Color.hairline.frame(height: 1)
                HStack(spacing: JournalStyle.Space.tight) {
                    historyButton(backwards: true, topic: topic)
                    historyButton(backwards: false, topic: topic)
                    Button { onSelect(topic.id) } label: {
                        HStack(spacing: JournalStyle.Space.small) {
                            Text(verbatim: topic.id)
                                .font(JournalStyle.TypeStyle.action).lineLimit(1).truncationMode(.middle)
                                .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)
                            ViewThatFits(in: .horizontal) {
                                Text("查看 \(topic.count) 条记录").fixedSize()
                                Text("\(topic.count) 条").fixedSize()
                            }
                            .font(JournalStyle.TypeStyle.label)
                            Image(systemName: JournalIcon.viewRecords).font(.caption)
                        }
                        .foregroundStyle(Color.leaf)
                        .padding(.horizontal, JournalStyle.Space.small)
                        .frame(minHeight: JournalStyle.tool)
                    }
                    .buttonStyle(JournalActionStyle())
                    .accessibilityLabel("查看「\(topic.id)」的 \(topic.count) 条记录")
                    .help("查看「\(topic.id)」的全部记录")
                    ToolButton(icon: JournalIcon.reset, label: "重置图谱", size: 17) {
                        trail.clear()
                        move(to: nil)
                    }
                    .disabled(graphCenter == nil && trail.back.isEmpty && trail.forward.isEmpty)
                    .accessibilityHint("清除浏览路径，回到推荐主题")
                    .help("回到推荐主题")
                }
                .padding(JournalStyle.Space.small)
            }
        }
        .paperSurface(radius: JournalStyle.Radius.card)
        .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.card, style: .continuous))
    }

    private func historyButton(backwards: Bool, topic: TopicGraph.Topic) -> some View {
        let neighbor = backwards ? trail.back.last : trail.forward.last
        let label = backwards ? "上一个主题" : "下一个主题"
        return ToolButton(icon: backwards ? JournalIcon.back : JournalIcon.forward, label: label, size: 14) {
            if let next = trail.step(from: topic.id, backwards: backwards) { move(to: next) }
        }
        .disabled(neighbor == nil)
        .accessibilityValue(neighbor ?? "")
        .help(neighbor.map { label + " · " + $0 } ?? label)
        #if os(macOS)
        .keyboardShortcut(backwards ? "[" : "]", modifiers: [.command, .option])
        #endif
    }

    private func clearSearch() {
        query = ""
        searching = false
        browsing = false
    }

    private func recenter(_ topic: String) {
        guard let center, topic != center else { clearSearch(); return }
        trail.visit(from: center)
        move(to: topic)
    }

    private func move(to topic: String?) {
        hoveredTopic = nil
        hoveredSource = nil
        graphCenter = topic
        clearSearch()
    }
}

private struct GraphTopicList: View {
    let topics: [TopicGraph.Topic]
    let revision: Int
    let center: String?
    let term: String
    let select: (String) -> Void
    let showAll: () -> Void

    private struct Search: Equatable {
        let revision: Int
        let term: String
    }
    @State private var result: (search: Search, topics: [TopicGraph.Topic])?

    var body: some View {
        let search = Search(revision: revision, term: term)
        let matches = term.isEmpty ? topics : result?.search == search ? result?.topics : nil
        VStack(spacing: JournalStyle.Space.small) {
            if let matches {
                if matches.isEmpty {
                    ScrollView {
                        JournalPageEmpty(title: "没有匹配的主题", detail: "试试更短的关键词。", icon: JournalIcon.search,
                                         actionTitle: "查看全部主题", action: showAll)
                            .journalScrollContent()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    HStack(spacing: JournalStyle.Space.small) {
                        Text(term.isEmpty ? "全部主题" : "搜索结果").font(JournalStyle.TypeStyle.section)
                        JournalCount(value: matches.count)
                        Spacer()
                        Text("记录数").font(JournalStyle.TypeStyle.caption).foregroundStyle(Color.quiet)
                    }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    .padding(.trailing, JournalStyle.Space.medium)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: JournalStyle.Space.tight) {
                                ForEach(matches) { topic in
                                    row(topic)
                                }
                            }
                            .padding(.trailing, JournalStyle.Space.tight)
                            .journalScrollContent()
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.interactively)
                        .onAppear {
                            if term.isEmpty, let center { proxy.scrollTo(center, anchor: .top) }
                        }
                    }
                    .id(term)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: search) {
            guard !term.isEmpty else { return }
            let task = Task.detached(priority: .userInitiated) { [topics, term] in
                try topics.filter {
                    try Task.checkCancellation()
                    return $0.id.localizedStandardContains(term)
                }
            }
            let filtered = await withTaskCancellationHandler {
                try? await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, let filtered else { return }
            result = (search, filtered)
        }
    }

    private func row(_ topic: TopicGraph.Topic) -> some View {
        let active = center == topic.id
        return Button { select(topic.id) } label: {
            HStack(spacing: JournalStyle.Space.medium) {
                Text(verbatim: topic.id).lineLimit(2).truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if active {
                    Image(systemName: JournalIcon.success).foregroundStyle(Color.leaf).accessibilityHidden(true)
                }
                Text("\(topic.count)").font(JournalStyle.TypeStyle.label)
                    .monospacedDigit().foregroundStyle(active ? Color.leaf : .quiet)
            }
            .font(JournalStyle.TypeStyle.body)
            .padding(.horizontal, JournalStyle.Space.medium).frame(minHeight: 44)
        }
        .buttonStyle(JournalActionStyle(selected: active))
        .accessibilityLabel("以\(topic.id)为中心")
        .accessibilityValue("\(topic.count) 条记录")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(topic.id)
    }
}

private struct TopicDiagram: View {
    let model: TopicGraph.Neighborhood
    let matches: [String: Int]
    let select: (String) -> Void
    let focus: (String) -> Void
    @Binding var hovered: String?
    let linked: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let layout = TopicLayout(size: size, count: model.nodes.count)
            let nodes = Array(model.nodes.prefix(layout.points.count))
            let edges = model.edges.filter { $0.to < nodes.count }
            let peak = edges.map(\.count).max() ?? 1
            let highlighted = enabled ? nodes.firstIndex { $0.id == (hovered ?? linked) } : nil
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
                            satellite(topic, width: layout.nodeWidth, expanded: layout.expanded)
                        }
                    }
                    .buttonStyle(.plain)
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: highlighted == index)
                    .onHover { inside in
                        if inside { hovered = topic.id }
                        else if hovered == topic.id { hovered = nil }
                    }
                    .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
                    .accessibilityAddTraits(index == 0 ? .isSelected : [])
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
                    Text(verbatim: caption(for: highlighted.map { nodes[$0] }))
                        .font(.system(size: 12)).foregroundStyle(Color.quiet)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, JournalStyle.Space.medium)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, JournalStyle.Space.medium).allowsHitTesting(false)
                }
            }
        }
    }

    private func caption(for topic: TopicGraph.Topic?) -> String {
        guard let topic else {
            return model.nodes.count == 1 ? "还没有明显关联的主题。" : "点周围的主题，切换中心。"
        }
        if let count = matches[topic.id] { return "\(topic.id) · 共同出现在 \(count) 条记录里" }
        return "查看「\(topic.id)」的全部记录"
    }

    private func centerNode(_ topic: TopicGraph.Topic, size: CGFloat) -> some View {
        VStack(spacing: 3) {
            Text(verbatim: topic.id)
                .font(.system(size: size > 92 ? 18 : 15, weight: .semibold))
                .lineLimit(size >= 112 ? 3 : 2).minimumScaleFactor(0.82)
            Text("\(topic.count) 条")
                .font(.system(size: size > 92 ? 13 : 12, weight: .medium, design: .rounded))
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.onPine)
        .padding(.horizontal, size >= 112 ? 13 : 9)
        .frame(width: size, height: size)
        .background(Color.pine, in: Circle())
        .overlay(Circle().strokeBorder(Color.honey, lineWidth: enabled && hovered == topic.id ? 3 : 2))
        .background(Circle().fill(Color.selection).padding(-7))
        .contentShape(Circle())
    }

    private func satellite(_ topic: TopicGraph.Topic, width: CGFloat, expanded: Bool) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: topic.id)
                .font(.system(size: width > 98 ? 15 : 13, weight: .semibold))
                .lineLimit(expanded ? 2 : 1).truncationMode(.middle).multilineTextAlignment(.center)
            Text("共同 \(matches[topic.id] ?? 0) 条")
                .font(.system(size: 12, design: .rounded)).foregroundStyle(Color.quiet)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minWidth: min(width, 64), maxWidth: width, minHeight: expanded ? 68 : 48)
        .background(enabled && (hovered ?? linked) == topic.id ? Color.selection : Color.paper,
                    in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.card)
            .strokeBorder(Color.leaf.opacity(enabled && (hovered ?? linked) == topic.id ? 0.6 : 0.23)))
        .shadow(color: Color.ink.opacity(0.06), radius: 4, y: 2)
        .contentShape(Rectangle())
    }
}

/// Diagonal anchors keep four long labels clear of the center, even on a phone.
private struct TopicLayout {
    let nodeWidth: CGFloat
    let diameter: CGFloat
    let expanded: Bool
    let points: [CGPoint]

    init(size: CGSize, count: Int) {
        let width = size.width, height = size.height - (size.height > 290 ? 28 : 0)
        expanded = size.height >= 350
        nodeWidth = max(66, min(width * 0.38, 152))
        diameter = max(64, min(124, width * 0.29, height * 0.35))
        let center = CGPoint(x: width / 2, y: height / 2)
        let inset = max(nodeWidth / 2 + 10, width * 0.21)
        let top = max(36, height * (count == 4 ? 0.16 : 0.19))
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
            // Leave room for the lower label, the halo and a short connector
            // without pushing the center into the two upper labels on a phone.
            let y = min(center.y, height - top - diameter / 2 - (expanded ? 56 : 44))
            points = [CGPoint(x: center.x, y: y), left, right, CGPoint(x: center.x, y: height - top)]
        default: points = [center, left, bottomRight, right, bottomLeft]
        }
    }
}
