import SwiftUI
import JournalCore

struct MarkdownBody: View {
    let text: String
    let onTopic: (String) -> Void
    let onReference: (UUID) -> Void
    let onToggleTask: ((Int) -> Void)?

    #if os(macOS)
    private let size: CGFloat = 16
    #else
    private let size: CGFloat = 17
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: JournalStyle.Space.tight) {
            ForEach(MarkdownPreview.blocks(text)) { block in
                line(block)
                    .padding(.leading, CGFloat(min(block.indent, 6)) * 16)
            }
        }
        .font(.system(size: size))
        .lineSpacing(4)
        .foregroundStyle(Color.ink)
        .tint(Color.leaf)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            if let id = JournalReference.target(for: url) {
                onReference(id)
                return .handled
            }
            if let topic = MarkdownInline.topic(for: url) {
                onTopic(topic)
                return .handled
            }
            return MarkdownInline.isWebLink(url) ? .systemAction : .discarded
        })
    }

    @ViewBuilder private func line(_ block: MarkdownPreview.Block) -> some View {
        let content = InlineText(source: block.text, kind: block.kind, size: size).equatable()
        switch block.kind {
        case .prose:
            content
        case .heading:
            content.font(.system(size: contentSize(block.kind, size), weight: .semibold))
                .padding(.top, block.id == 0 ? 0 : 5)
        case .quote:
            content.foregroundStyle(Color.quiet)
                .padding(.leading, JournalStyle.Space.medium).padding(.vertical, 2)
                .overlay(alignment: .leading) { Capsule().fill(Color.leaf.opacity(0.55)).frame(width: 3) }
        case .bullet(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: marker).foregroundStyle(Color.leaf).frame(minWidth: 15)
                content
            }
        case .task(let done):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button { onToggleTask?(block.id) } label: {
                    Image(systemName: done ? JournalIcon.checked : JournalIcon.unchecked)
                        .font(.system(size: size + 2))
                        .foregroundStyle(done ? Color.leaf : .quiet)
                        .frame(width: 23, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(JournalActionStyle())
                .disabled(onToggleTask == nil)
                .accessibilityLabel(onToggleTask == nil ? (done ? "已完成" : "未完成") :
                                    (done ? "标为未完成" : "标为完成"))
                content.strikethrough(done).foregroundStyle(done ? Color.quiet : .ink)
            }
        case .code:
            Text(verbatim: block.text)
                .font(.system(size: size - 1, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
        }
    }
}

private func contentSize(_ kind: MarkdownPreview.Kind, _ base: CGFloat) -> CGFloat {
    guard case .heading(let level) = kind else { return base }
    return base + max(1, 11 - CGFloat(level) * 3)
}

/// Hovering a row or toggling another task should not re-parse each unchanged paragraph.
private struct InlineText: View, Equatable {
    let source: String
    let kind: MarkdownPreview.Kind
    let size: CGFloat

    var body: some View {
        if source.isEmpty {
            Text(verbatim: " ")
        } else if source.utf8.count > 32_768 {
            Text(verbatim: source)
        } else {
            let rendered = MarkdownInline.render(source)
            #if os(macOS)
            if rendered.runs.contains(where: { $0.link != nil }) {
                LinkedParagraph(text: rendered, kind: kind, size: contentSize(kind, size))
                    .alignmentGuide(.firstTextBaseline) { _ in NSFont.systemFont(ofSize: size).ascender }
            } else {
                Text(rendered)
            }
            #else
            Text(rendered)
            #endif
        }
    }
}

#if os(macOS)
/// Keep the whole paragraph in one text container for native selection, wrapping and link activation.
private struct LinkedParagraph: NSViewRepresentable {
    let text: AttributedString
    let kind: MarkdownPreview.Kind
    let size: CGFloat

    func makeNSView(context: Context) -> LinkTextView {
        let view = LinkTextView(usingTextLayoutManager: false)
        view.drawsBackground = false
        view.isEditable = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.displaysLinkToolTips = false
        return view
    }

    func updateNSView(_ view: LinkTextView, context: Context) {
        view.applyJournalAppearance(context.environment)
        view.openURL = context.environment.openURL
        if view.isSelectable != context.environment.isEnabled {
            view.clearHighlight()
            view.isSelectable = context.environment.isEnabled
        }
        let value = attributedText()
        guard view.textStorage?.isEqual(to: value) != true else { return }
        view.clearHighlight()
        view.textStorage?.setAttributedString(value)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LinkTextView, context: Context) -> CGSize? {
        guard let manager = nsView.layoutManager, let container = nsView.textContainer else { return nil }
        let width = proposal.width.flatMap { $0.isFinite ? max(1, $0) : nil }
        container.containerSize = NSSize(width: width ?? 1_000_000, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let rect = manager.usedRect(for: container)
        return CGSize(width: width ?? ceil(rect.width), height: ceil(max(rect.maxY, manager.extraLineFragmentRect.maxY)))
    }

    private func attributedText() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let result = NSMutableAttributedString()
        let heading: Bool
        if case .heading = kind { heading = true } else { heading = false }
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            let weight: NSFont.Weight = intent.contains(.stronglyEmphasized) ? .bold : (heading ? .semibold : .regular)
            var font = intent.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                                              : NSFont.systemFont(ofSize: size, weight: weight)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .paragraphStyle: paragraph,
                .foregroundColor: NSColor(kind == .quote || kind == .task(true) ? Color.quiet : Color.ink)
            ]
            if kind == .task(true) || intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let url = run.link {
                attributes[.foregroundColor] = NSColor(Color.leaf)
                attributes[.link] = url
            }
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return result
    }
}

private final class LinkTextView: NSTextView {
    private static let activeLinkColor = NSColor(Color.linkHover)
    var openURL: OpenURLAction?
    private var highlighted: NSRange?
    private var tracking: NSTrackingArea?

    override func clicked(onLink link: Any, at index: Int) {
        // Route through the same topic and web URL policy as SwiftUI.Text on iOS.
        guard isSelectable, let url = link as? URL else { return }
        openURL?(url)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved,
                                                        .mouseEnteredAndExited], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHighlight(event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHighlight(event)
    }

    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        updateHighlight(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        clearHighlight()
    }

    func clearHighlight() {
        guard let highlighted else { return }
        for key: NSAttributedString.Key in [.foregroundColor, .backgroundColor, .underlineStyle] {
            layoutManager?.removeTemporaryAttribute(key, forCharacterRange: highlighted)
        }
        self.highlighted = nil
    }

    private func updateHighlight(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { clearHighlight(); return }
        let target = linkRange(at: point)
        let cursor: NSCursor = target != nil ? .pointingHand : (isSelectable ? .iBeam : .arrow)
        if NSCursor.current != cursor { cursor.set() }
        guard target != highlighted else { return }
        clearHighlight()
        guard let target else { return }
        highlighted = target
        layoutManager?.addTemporaryAttributes([
            .foregroundColor: Self.activeLinkColor,
            .backgroundColor: NSColor(Color.selection), .underlineStyle: NSUnderlineStyle.single.rawValue
        ], forCharacterRange: target)
    }

    private func linkRange(at point: NSPoint) -> NSRange? {
        guard isSelectable, let layoutManager, let textContainer, let textStorage else { return nil }
        // TextKit returns the nearest glyph even beyond the last word of a short line.
        let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: location, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
                .contains(location) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        var range = NSRange()
        guard index < textStorage.length,
              textStorage.attribute(.link, at: index, longestEffectiveRange: &range,
                                    in: NSRange(location: 0, length: textStorage.length)) != nil else { return nil }
        return range
    }
}
#endif
