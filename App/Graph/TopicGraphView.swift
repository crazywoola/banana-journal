import SwiftUI
import JournalCore

struct TopicGraphView: View {
    let entries: [JournalEntry]
    let revision: Int
    @Binding var graphCenter: String?
    let onSelect: (String) -> Void

    @State private var graph: TopicGraph?
    @State private var neighborhood: TopicGraph.Neighborhood?
    @State private var query = ""
    @FocusState private var searching: Bool

    private var center: String? { neighborhood?.nodes.first?.id }
    private var keyboardActive: Bool {
        #if os(iOS)
        searching
        #else
        false
        #endif
    }

    var body: some View {
        GeometryReader { viewport in
            if let graph, let neighborhood {
                if graph.topics.isEmpty {
                    empty
                } else {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let topics = term.isEmpty ? graph.topics : graph.topics.filter { $0.id.localizedStandardContains(term) }
                    let width = viewport.size.width
                    if width >= 610 {
                        HStack(alignment: .top, spacing: 20) {
                            diagram(neighborhood, graph: graph)
                            VStack(spacing: JournalStyle.Space.medium) {
                                searchField
                                listHeading(topics.count)
                                ScrollView {
                                    rows(topics, graph: graph).journalScrollContent()
                                }
                                .id(term)
                                .scrollDismissesKeyboard(.interactively)
                            }
                            .frame(width: min(310, max(208, width * 0.30)))
                        }
                    } else {
                        // Keep search above the keyboard and use one scroll surface for
                        // the map and list. The diagram folds away during a search.
                        VStack(spacing: JournalStyle.Space.medium) {
                            searchField
                            ScrollViewReader { scroll in
                                ScrollView {
                                    VStack(spacing: 10) {
                                        if !keyboardActive && term.isEmpty {
                                            diagram(neighborhood, graph: graph)
                                                .frame(height: min(440, max(288, viewport.size.height * 0.54)))
                                        }
                                        listHeading(topics.count)
                                    }
                                    .journalScrollContent()
                                    .id(0)
                                    .padding(.bottom, JournalStyle.Space.small)
                                    rows(topics, graph: graph) { scroll.scrollTo(0, anchor: .top) }
                                }
                                .onChange(of: searching) { scroll.scrollTo(0, anchor: .top) }
                                .onChange(of: term) { scroll.scrollTo(0, anchor: .top) }
                                .scrollDismissesKeyboard(.interactively)
                            }
                        }
                    }
                }
            } else {
                ProgressView("正在整理主题…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(Color.leaf)
        .task(id: revision) {
            let work = Task.detached(priority: .userInitiated) { [entries] in
                TopicGraph(entries: entries)
            }
            let updated = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            let current = graphCenter.flatMap { name in updated.topics.contains { $0.id == name } ? name : nil }
            graph = updated
            neighborhood = updated.neighborhood(around: current, limit: 10)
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

    private var searchField: some View {
        HStack(spacing: JournalStyle.Space.small) {
            Image(systemName: JournalIcon.search).foregroundStyle(Color.hint)
            TextField("搜索主题", text: $query)
                .textFieldStyle(.plain)
                .focused($searching)
                .onSubmit { searching = false }
                #if os(macOS)
                .onExitCommand { clearSearch() }
                #else
                .submitLabel(.search)
                .autocorrectionDisabled()
                #endif
            if !query.isEmpty || searching {
                Button(action: clearSearch) {
                    Image(systemName: JournalIcon.clear).foregroundStyle(Color.quiet)
                        .frame(width: 30, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .font(.system(size: 15))
        .padding(.leading, JournalStyle.Space.medium).padding(.trailing, 7).frame(height: 42)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.button))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.button).stroke(searching ? Color.leaf : .hairline))
    }

    private func listHeading(_ count: Int) -> some View {
        HStack {
            Text(query.isEmpty ? "全部主题" : "搜索结果").font(.system(size: 15, weight: .semibold))
            Text("\(count)").font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.quiet)
            Spacer()
            Text("记录数").font(.system(size: 12)).foregroundStyle(Color.hint)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
    }

    private func rows(_ topics: [TopicGraph.Topic], graph: TopicGraph, afterFocus: @escaping () -> Void = {}) -> some View {
        LazyVStack(spacing: 3) {
            if topics.isEmpty {
                Text("没有匹配的主题").font(.callout).foregroundStyle(Color.quiet).padding(.vertical, 28)
            }
            ForEach(topics) { topic in
                let active = center == topic.id
                HStack(spacing: 0) {
                    Button {
                        focus(topic.id, graph: graph)
                        afterFocus()
                    } label: {
                        Image(systemName: active ? JournalIcon.center : JournalIcon.neighbor)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(active ? Color.leaf : .hint)
                            .frame(width: 42, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("以\(topic.id)为中心")
                    .help("以此主题为中心")
                    Button { select(topic.id) } label: {
                        HStack(spacing: JournalStyle.Space.small) {
                            Text(verbatim: topic.id)
                                .font(.system(size: 15, weight: active ? .semibold : .regular))
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text("\(topic.count)").font(.system(size: 14, design: .rounded))
                                .foregroundStyle(active ? Color.leaf : .quiet)
                            Image(systemName: JournalIcon.forward).font(.system(size: 10)).foregroundStyle(Color.hint)
                        }
                        .padding(.trailing, 10).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
                    .help(topic.id)
                }
                .buttonStyle(.plain)
                .background(active ? Color.selection : Color.canvas, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.row))
            }
        }
    }

    private func diagram(_ model: TopicGraph.Neighborhood, graph: TopicGraph) -> some View {
        VStack(spacing: 0) {
            TopicDiagram(model: model, select: select) { focus($0, graph: graph) }
            Rectangle().fill(Color.hairline).frame(height: 1)
            HStack(spacing: JournalStyle.Space.small) {
                Image(systemName: JournalIcon.center).font(JournalStyle.TypeStyle.body).foregroundStyle(Color.leaf)
                Text(verbatim: model.nodes.first?.id ?? "").lineLimit(1)
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                if let topic = model.nodes.first {
                    Button { select(topic.id) } label: {
                        HStack(spacing: 5) {
                            Text("查看 \(topic.count) 条记录")
                            Image(systemName: JournalIcon.viewRecords).font(JournalStyle.TypeStyle.caption)
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.leaf)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .fixedSize()
                    .buttonStyle(.plain)
                }
            }.padding(.horizontal, 14)
        }
        .background(Color.paper, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
        .clipShape(RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: JournalStyle.Radius.card).stroke(Color.hairline))
    }

    private func clearSearch() {
        query = ""
        searching = false
    }

    private func focus(_ topic: String, graph: TopicGraph) {
        graphCenter = topic
        neighborhood = graph.neighborhood(around: topic, limit: 10)
        clearSearch()
    }

    private func select(_ name: String) {
        searching = false
        onSelect(name)
    }
}

private struct TopicDiagram: View {
    let model: TopicGraph.Neighborhood
    let select: (String) -> Void
    let focus: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let layout = TopicLayout(size: size, count: model.nodes.count)
            let nodes = Array(model.nodes.prefix(layout.points.count))
            let edges = model.edges.filter { $0.to < nodes.count }
            let peak = edges.map(\.count).max() ?? 1
            let highlighted = nodes.firstIndex { $0.id == hovered }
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
                    Button { select(topic.id) } label: {
                        if index == 0 {
                            centerNode(topic, size: layout.diameter)
                        } else {
                            satellite(topic, width: layout.nodeWidth)
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? topic.id : nil }
                    .accessibilityLabel("\(topic.id)，\(topic.count) 条记录")
                    .accessibilityHint("查看相关记录")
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
                    Text(nodes.count == 1 ? "同一条记录里加入其他主题，即可建立关联。" : "线越粗，在同一条记录中出现的次数越多。")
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
        .overlay(Circle().stroke(Color.honey, lineWidth: hovered == topic.id ? 4 : 2))
        .background(Circle().fill(Color.selection).padding(-7))
        .contentShape(Circle())
    }

    private func satellite(_ topic: TopicGraph.Topic, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: topic.id)
                .font(.system(size: width > 98 ? 15 : 13, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
            Text("\(topic.count) 条")
                .font(.system(size: 12, design: .rounded)).foregroundStyle(Color.quiet)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: min(width, 64), maxWidth: width, minHeight: 48)
        .background(hovered == topic.id ? Color.selection : Color.paper, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.leaf.opacity(hovered == topic.id ? 0.6 : 0.23)))
        .shadow(color: Color.ink.opacity(0.06), radius: 4, y: 2)
        .contentShape(Rectangle())
    }
}

/// Fit the strongest neighbors on an ellipse. Keep the central topic readable
/// and cap the visible neighbors at the number of labels the viewport can hold.
private struct TopicLayout {
    let nodeWidth: CGFloat
    let diameter: CGFloat
    let points: [CGPoint]

    init(size: CGSize, count: Int) {
        let capacity: Int
        if size.height < 240 { capacity = 2 }
        else if size.width >= 620 && size.height >= 440 { capacity = 10 }
        else if size.width >= 460 && size.height >= 330 { capacity = 8 }
        else { capacity = 6 }
        let neighbors = min(capacity, max(0, count - 1))
        let width = size.width, height = size.height - (size.height > 290 ? 24 : 0)
        let fraction: CGFloat = neighbors >= 7 ? 0.21 : neighbors == 5 ? 0.25 : 0.28
        nodeWidth = max(54, min(width * fraction, 144))
        diameter = max(58, min(124, width * 0.255, height * 0.32))
        let center = CGPoint(x: width / 2, y: height / 2)
        if count == 0 {
            points = []
        } else if neighbors == 1 {
            points = [CGPoint(x: width * 0.29, y: height * 0.56),
                      CGPoint(x: width * 0.74, y: height * 0.44)]
        } else {
            var result = [center]
            let rx = max(0, width / 2 - nodeWidth / 2 - 12)
            let ry = max(0, height / 2 - 37)
            for index in 0..<neighbors {
                let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(neighbors)
                result.append(CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle)))
            }
            points = result
        }
    }
}
