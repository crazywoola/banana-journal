import SwiftUI
import UniformTypeIdentifiers

/// Keep attachments separate from the text storage, its caret and undo history.
enum EditorMediaInput {
    case file(URL)
    #if os(macOS)
    case image(Data, UTType)
    #else
    case provider(NSItemProvider, UTType)
    #endif
}

/// The native text view owns selection, dictation and uncommitted IME input.
/// SwiftUI only receives committed text, so draft writes cannot save a phonetic candidate.
@MainActor
struct NativeJournalEditor {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var isComposing: Bool
    @Binding var insertion: String?
    var fontSize: CGFloat? = nil
    var fontDesign: Font.Design = .default
    var onOpenTopic: ((String) -> Void)? = nil
    var onOpenReference: ((UUID) -> Void)? = nil
    var onMedia: (([EditorMediaInput]) -> Void)? = nil
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject {
        private var model: NativeJournalEditor
        private var applyingText = false
        private var appliedFont: WritingFont?
        private var hasPendingUpdate = false
        private weak var editor: JournalTextView?
        let history = UndoManager()
        var openTopic: ((String) -> Void)? { model.onOpenTopic }
        var openReference: ((UUID) -> Void)? { model.onOpenReference }
        var receiveMedia: (([EditorMediaInput]) -> Void)? { model.onMedia }

        init(_ model: NativeJournalEditor) {
            self.model = model
            super.init()
            // A native undo can update the backing storage without calling didChangeText.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(historyChanged(_:)), name: name, object: history
                )
            }
        }

        func attach(to view: JournalTextView) {
            editor = view
            view.bridge = self
            view.delegate = self
            #if os(macOS)
            view.textColor = NSColor(Color.ink)
            view.insertionPointColor = NSColor(Color.leaf)
            // Undo can bypass shouldChangeText and move the highlighted range.
            for name in [Notification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] {
                NotificationCenter.default.addObserver(
                    view, selector: #selector(view.willChangeHistory(_:)), name: name, object: history
                )
            }
            #else
            view.tintColor = UIColor(Color.leaf)
            #endif
        }

        @objc private func historyChanged(_ notification: Notification) {
            if let editor { textChanged(in: editor) }
        }

        func update(_ model: NativeJournalEditor, in view: JournalTextView, environment: EnvironmentValues) {
            self.model = model
            view.applyJournalAppearance(environment)
            if !view.hasComposition {
                // Only an external change may reset selection and undo history.
                // Applying a font should never rewrite the body or disturb an IME.
                applyingText = true
                if view.contents != model.text {
                    view.load(model.text)
                    history.removeAllActions()
                    appliedFont = nil
                }
                let font = WritingFont(size: model.fontSize, design: model.fontDesign)
                if appliedFont != font {
                    view.font = font.native
                    appliedFont = font
                }
                applyingText = false
            }
            // Read both bindings even on initial autofocus. Otherwise SwiftUI
            // can miss the very first toolbar tap in an empty quick capture.
            let hasInsertion = model.insertion != nil
            if model.focused != view.hasFocus || hasInsertion {
                scheduleUpdate(in: view)
            }
        }

        // Becoming first responder and consuming an insertion both change bindings.
        // Do this after SwiftUI's update and once the view is in a window.
        func scheduleUpdate(in view: JournalTextView) {
            guard !hasPendingUpdate else { return }
            hasPendingUpdate = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.hasPendingUpdate = false
                guard let view, view.window != nil, view.bridge === self else { return }
                if let value = self.model.insertion, !view.hasComposition {
                    view.setFocus(true)
                    self.model.insertion = nil
                    view.insertAtSelection(value)
                } else if self.model.focused != view.hasFocus {
                    view.setFocus(self.model.focused)
                }
            }
        }

        func focusChanged(_ focused: Bool) {
            if model.focused != focused { model.focused = focused }
        }

        func textChanged(in view: JournalTextView) {
            guard !applyingText else { return }
            let composing = view.hasComposition
            if model.isComposing != composing { model.isComposing = composing }
            guard !composing else { return }
            // Canonically equivalent accents can have different native caret offsets.
            let value = view.contents
            if !model.text.utf8.elementsEqual(value.utf8) { model.text = value }
            if model.insertion != nil { scheduleUpdate(in: view) }
        }

        func submit(from view: JournalTextView) {
            guard !view.hasComposition else { return }
            textChanged(in: view)
            model.onSubmit()
        }
    }
}

private struct WritingFont: Equatable {
    let size: CGFloat?
    let design: Font.Design

    #if os(macOS)
    typealias Descriptor = NSFontDescriptor
    var native: NSFont {
        let base = NSFont.systemFont(ofSize: size ?? 16)
        guard design != .default, let face = base.fontDescriptor.withDesign(systemDesign) else { return base }
        return NSFont(descriptor: face, size: base.pointSize) ?? base
    }
    #else
    typealias Descriptor = UIFontDescriptor
    var native: UIFont {
        guard size != nil || design != .default else { return .preferredFont(forTextStyle: .body) }
        let base = UIFont.systemFont(ofSize: size ?? 17)
        let font = base.fontDescriptor.withDesign(systemDesign).map { UIFont(descriptor: $0, size: base.pointSize) }
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: font ?? base)
    }
    #endif

    private var systemDesign: Descriptor.SystemDesign {
        switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
    }
}

// AppKit and UIKit both express selections in UTF-16. Keep the edit and the
// resulting selection together, including when a selection spans multiple lines.
private struct MarkdownEdit {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    // A second tap after typing leaves the auto-paired brackets. Moving the
    // caret must not create an undo step or delete the previous character.
    static func topicExit(_ token: String, in text: String, selection: NSRange) -> NSRange? {
        guard token == "[[", selection.length == 0, let caret = Range(selection, in: text)?.lowerBound,
              text[caret...].hasPrefix("]]") else { return nil }
        let prefix = text[..<caret]
        guard let bracket = prefix.lastIndex(where: { $0 == "[" || $0 == "]" || $0.isNewline }),
              prefix[...bracket].hasSuffix("[["), prefix.index(after: bracket) != caret else { return nil }
        return NSRange(location: selection.location + 2, length: 0)
    }

    static func make(_ token: String, in text: String, selection: NSRange) -> Self? {
        guard !token.isEmpty, let bounds = Range(selection, in: text) else { return nil }
        let source = text as NSString
        let selected = String(text[bounds])
        switch token {
        case "**", "*", "~~", "`", "[[":
            let close = token == "[[" ? "]]" : token
            let width = token.utf16.count
            func surrounded(_ range: NSRange) -> Bool {
                guard range.location >= 0, NSMaxRange(range) <= source.length else { return false }
                return source.substring(with: NSRange(location: range.location, length: width)) == token
                    && source.substring(with: NSRange(location: NSMaxRange(range) - width, length: width)) == close
            }
            let outer = NSRange(location: selection.location - width, length: selection.length + width * 2)
            // Applying italic to bold should produce ***text***, not *text*.
            let isBold = token == "*" && text[..<bounds.lowerBound].hasSuffix("**")
                && text[bounds.upperBound...].hasPrefix("**") && !text[..<bounds.lowerBound].hasSuffix("***")
            if surrounded(outer), !isBold {
                return Self(range: outer, replacement: selected,
                            selection: NSRange(location: outer.location, length: selection.length))
            }
            if selection.length >= 2 * width, surrounded(selection),
               !(token == "*" && selected.hasPrefix("**") && !selected.hasPrefix("***")) {
                let inner = NSRange(location: selection.location + width, length: selection.length - 2 * width)
                return Self(range: selection, replacement: source.substring(with: inner),
                            selection: NSRange(location: selection.location, length: inner.length))
            }
            return Self(range: selection, replacement: token + selected + close,
                        selection: NSRange(location: selection.location + width, length: selection.length))
        case "# ", "> ", "- ", "- [ ] ":
            return lineEdit(token, source: source, selection: selection)
        case "#":
            let previous = text[..<bounds.lowerBound].last
            let needsSpace = previous.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
            let prefix = needsSpace ? " #" : "#"
            return Self(range: selection, replacement: prefix + selected,
                        selection: NSRange(location: selection.location + prefix.utf16.count, length: selection.length))
        default:
            // Selecting a journal in the picker must never discard the current
            // selection. Also avoid turning the reference into a Markdown image.
            if token.hasPrefix("[↗ ") && token.contains(".md#bj-") {
                let previous = text[..<bounds.upperBound].last
                let separator = previous == "!" || previous == "\\" ? " " : ""
                let value = separator + token
                return Self(range: NSRange(location: NSMaxRange(selection), length: 0), replacement: value,
                            selection: NSRange(location: NSMaxRange(selection) + value.utf16.count, length: 0))
            }
            return Self(range: selection, replacement: token,
                        selection: NSRange(location: selection.location + token.utf16.count, length: 0))
        }
    }

    private static func lineEdit(_ token: String, source: NSString, selection: NSRange) -> Self {
        let lines = source.lineRange(for: selection)
        let markers = ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "> ", "# ", "## ", "### ", "#### ", "##### ", "###### "]
        var prefixes: [(range: NSRange, matches: Bool)] = []
        var cursor = lines.location
        repeat {
            let line = source.lineRange(for: NSRange(location: cursor, length: 0))
            let content = source.substring(with: line)
            let indentation = content.prefix { $0 == " " || $0 == "\t" }
            let body = content.dropFirst(indentation.count)
            let marker = markers.first(where: body.hasPrefix) ?? ""
            let matches = marker == token || (token == "- [ ] " && ["- [x] ", "- [X] "].contains(marker))
            let range = NSRange(location: cursor + indentation.utf16.count, length: marker.utf16.count)
            prefixes.append((range, matches))
            cursor = NSMaxRange(line)
        } while cursor < NSMaxRange(lines)

        // Toggle a uniform selection off. For a mixed selection, preserve tasks
        // already checked while applying the new style to the remaining lines.
        let remove = prefixes.allSatisfy(\.matches)
        var start = selection.location
        var end = NSMaxRange(selection)
        var replacement = ""
        cursor = lines.location
        for (range, matches) in prefixes {
            let prefix = remove ? "" : (matches ? source.substring(with: range) : token)
            replacement += source.substring(with: NSRange(location: cursor, length: range.location - cursor))
            replacement += prefix
            cursor = NSMaxRange(range)
            func delta(at index: Int) -> Int {
                guard index >= range.location else { return 0 }
                return prefix.utf16.count - min(range.length, index - range.location)
            }
            start += delta(at: selection.location)
            end += delta(at: NSMaxRange(selection))
        }
        replacement += source.substring(with: NSRange(location: cursor, length: NSMaxRange(lines) - cursor))
        return Self(range: lines, replacement: replacement, selection: NSRange(location: start, length: end - start))
    }
}

#if os(macOS)
extension NSTextView {
    // The app and the system may use different appearances. Keep stored, selected
    // and newly typed text dynamic instead of rewriting attributes on each switch.
    func applyJournalAppearance(_ environment: EnvironmentValues) {
        let dark = environment.colorScheme == .dark
        let name: NSAppearance.Name
        if environment.colorSchemeContrast == .increased {
            name = dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua
        } else {
            name = dark ? .darkAqua : .aqua
        }
        if appearance?.name != name { appearance = NSAppearance(named: name) }
    }
}

// Limit hit testing to a small part of the hovered line, even in a long journal.
struct EditorLink: Equatable {
    enum Target: Equatable { case topic(String), web(URL), entry(UUID) }
    let range: NSRange
    let target: Target

    private static let pattern = try? NSRegularExpression(
        pattern: #"`[^`\r\n]*`|(?<!\\)\[\[([^\[\]|\r\n]+)(?:\|[^\[\]\r\n]*)?\]\]"#
            + #"|(?<![\p{L}\p{N}_\\])[#＃]([\p{L}\p{N}_][\p{L}\p{N}\p{M}_\-/]*)"#
            + #"|(?<![!\\])\[[^\[\]\r\n]*\]\((https?://(?:[^\s()<>]|\([^\s()<>]*\))+)\)"#
            + #"|((?:https?://|www\.)(?:[^\s<>"\[\]()，。！？、；：]|\([^\s()<>]*\))+)"#
            + #"|(?<![!\\])\[[^\[\]\r\n]+\]\([0-9]{4}-[0-9]{2}-[0-9]{2}\.md#bj-([a-f0-9-]{36})\)"#,
        options: .caseInsensitive
    )

    static func at(_ index: Int, in text: NSString) -> Self? {
        guard let pattern, index >= 0, index < text.length else { return nil }
        let offset = max(index - 1024, 0)
        let sample = text.substring(with: NSRange(location: offset, length: min(index + 1024, text.length) - offset))
        let local = sample as NSString
        let cursor = index - offset
        let line = local.lineRange(for: NSRange(location: cursor, length: 0))
        for match in pattern.matches(in: sample, range: line) where NSLocationInRange(cursor, match.range) {
            // Never navigate to a target cut off by the sample boundary.
            if offset > 0 && match.range.location == 0 { return nil }
            if offset + local.length < text.length && NSMaxRange(match.range) == local.length { return nil }
            var range = NSRange(location: match.range.location + offset, length: match.range.length)
            for capture in 1..<match.numberOfRanges where match.range(at: capture).location != NSNotFound {
                var value = local.substring(with: match.range(at: capture))
                if capture == 5 {
                    guard let id = UUID(uuidString: value) else { return nil }
                    return Self(range: range, target: .entry(id))
                }
                if capture <= 2 {
                    let topic = value.trimmingCharacters(in: .whitespaces)
                    return topic.isEmpty ? nil : Self(range: range, target: .topic(topic))
                }
                if capture == 4 {
                    while let last = value.last, ".,;:!?‘’“”»".contains(last) {
                        value.removeLast()
                        range.length -= 1
                    }
                    guard NSLocationInRange(index, range) else { return nil }
                    if value.lowercased().hasPrefix("www.") { value = "https://" + value }
                }
                guard let url = URL(string: value), url.host?.isEmpty == false else { return nil }
                return Self(range: range, target: .web(url))
            }
        }
        return nil
    }
}

extension NativeJournalEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        makeScrollView(coordinator: context.coordinator)
    }

    func makeScrollView(coordinator: Coordinator) -> NSScrollView {
        // AppKit configures the text container to wrap and track the scroll view's width.
        let scroll = JournalTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        // Keep the clip view for scrolling and caret tracking. A legacy scroller
        // would narrow the text and rewrap lines as soon as the draft overflows.
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        let view = scroll.documentView as! JournalTextView
        coordinator.attach(to: view)
        view.isRichText = false
        view.importsGraphics = false
        view.updateDragTypeRegistration()
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.font = .systemFont(ofSize: 16)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        view.defaultParagraphStyle = paragraph
        view.typingAttributes[.paragraphStyle] = paragraph
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let view = scroll.documentView as? JournalTextView {
            context.coordinator.update(self, in: view, environment: context.environment)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        (scroll.documentView as? JournalTextView)?.delegate = nil
        (scroll.documentView as? JournalTextView)?.bridge = nil
    }
}

extension NativeJournalEditor.Coordinator: NSTextViewDelegate {
    func undoManager(for view: NSTextView) -> UndoManager? { history }
}

final class JournalTextView: NSTextView {
    weak var bridge: NativeJournalEditor.Coordinator?

    private var unmarking = false
    private var linkTracking: NSTrackingArea?
    private var hoveredLink: EditorLink?
    var hasComposition: Bool { unmarking || hasMarkedText() }
    var contents: String { string }
    var hasFocus: Bool { window?.firstResponder === self }

    override func scrollWheel(with event: NSEvent) {
        // A short draft should not trap the wheel over the journal feed.
        if let scroll = enclosingScrollView, bounds.height <= scroll.contentSize.height,
           let feed = scroll.enclosingScrollView {
            feed.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    // Register with NSTextView so both Finder drops and the system Paste menu
    // reach the same path. Only screenshots/bitmap copies need in-memory bytes.
    private static let imageTypes: [UTType] = [.png, .jpeg, .heic, .heif, .gif, .webP, .tiff]
    private var mediaTypes: [NSPasteboard.PasteboardType] {
        guard bridge?.receiveMedia != nil else { return [] }
        return [.fileURL] + Self.imageTypes.map { .init($0.identifier) }
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        mediaTypes + super.readablePasteboardTypes
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        mediaTypes + super.acceptableDragTypes
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        guard mediaTypes.contains(type) else { return super.dragOperation(for: dragInfo, type: type) }
        return isEditable && !hasComposition ? .copy : []
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let receive = bridge?.receiveMedia, mediaTypes.contains(type) else {
            return super.readSelection(from: board, type: type)
        }
        guard isEditable, !hasComposition else { return false }
        let files = board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier, UTType.movie.identifier, UTType.video.identifier]
        ]) as? [URL] ?? []
        if !files.isEmpty {
            receive(files.map(EditorMediaInput.file))
            return true
        }
        let images = (board.pasteboardItems ?? []).compactMap { item -> EditorMediaInput? in
            guard !item.types.contains(.fileURL),
                  let format = Self.imageTypes.first(where: { item.types.contains(.init($0.identifier)) }),
                  let data = item.data(forType: .init(format.identifier)) else { return nil }
            return .image(data, format)
        }
        guard !images.isEmpty else { return super.readSelection(from: board, type: type) }
        receive(images)
        return true
    }

    func load(_ value: String) {
        highlight(nil)
        string = value
        setSelectedRange(NSRange(location: value.utf16.count, length: 0))
    }

    func setFocus(_ focused: Bool) {
        if focused != hasFocus { window?.makeFirstResponder(focused ? self : nil) }
    }

    func insertAtSelection(_ value: String) {
        guard !hasComposition else { return }
        if let caret = MarkdownEdit.topicExit(value, in: string, selection: selectedRange()) {
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
            return
        }
        guard let edit = MarkdownEdit.make(value, in: string, selection: selectedRange()),
              shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        breakUndoCoalescing()
        let styled = NSAttributedString(string: edit.replacement, attributes: typingAttributes)
        textStorage?.replaceCharacters(in: edit.range, with: styled)
        setSelectedRange(edit.selection)
        didChangeText()
        breakUndoCoalescing()
        scrollRangeToVisible(selectedRange())
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { bridge?.scheduleUpdate(in: self) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard linkTracking == nil else { return }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        linkTracking = area
    }

    func link(at point: NSPoint) -> EditorLink? {
        guard !hasComposition, let source = textStorage?.mutableString else { return nil }
        let index = characterIndex(for: point)
        // characterIndex returns the nearest insertion even below or beside the text.
        guard index < source.length,
              firstRect(forCharacterRange: source.rangeOfComposedCharacterSequence(at: index),
                        actualRange: nil).contains(point) else { return nil }
        if let hoveredLink, NSLocationInRange(index, hoveredLink.range) { return hoveredLink }
        return EditorLink.at(index, in: source)
    }

    func highlight(_ link: EditorLink?) {
        guard hoveredLink != link else { return }
        if let previous = hoveredLink { shade(previous.range, color: nil) }
        hoveredLink = link
        if let link { shade(link.range, color: NSColor(Color.selection)) }
    }

    @objc func willChangeHistory(_ notification: Notification) { highlight(nil) }

    // Rendering attributes leave the underlying text storage and undo stack alone.
    private func shade(_ range: NSRange, color: NSColor?) {
        guard let storage = textStorage, NSMaxRange(range) <= storage.length else { return }
        if let layout = textLayoutManager, let content = layout.textContentManager {
            guard let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length),
                  let span = NSTextRange(location: start, end: end) else { return }
            if let color { layout.addRenderingAttribute(.backgroundColor, value: color, for: span) }
            else { layout.removeRenderingAttribute(.backgroundColor, for: span) }
        } else if let color {
            layoutManager?.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        } else {
            layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
    }

    private func trackLink(_ event: NSEvent) {
        guard let window else { return }
        let target = link(at: window.convertPoint(toScreen: event.locationInWindow))
        highlight(target)
        (target == nil ? NSCursor.iBeam : .pointingHand).set()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        trackLink(event)
    }

    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        trackLink(event)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === linkTracking { highlight(nil) }
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        highlight(nil)
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           let window, let link = link(at: window.convertPoint(toScreen: event.locationInWindow)) {
            switch link.target {
            case .topic(let name):
                if let open = bridge?.openTopic { open(name); return }
            case .entry(let id):
                if let open = bridge?.openReference { open(id); return }
            case .web(let url):
                NSWorkspace.shared.open(url)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        highlight(nil)
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { bridge?.focusChanged(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { bridge?.focusChanged(false) }
        return resigned
    }

    override func didChangeText() {
        super.didChangeText()
        bridge?.textChanged(in: self)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        // Cancelling a candidate can clear the mark after didChangeText runs.
        if !hasMarkedText() { bridge?.textChanged(in: self) }
    }

    override func unmarkText() {
        // AppKit first removes the candidate and then inserts the committed string.
        // Publishing that intermediate deletion can clear a draft's associated date.
        unmarking = true
        super.unmarkText()
        unmarking = false
        bridge?.textChanged(in: self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if hasFocus, modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "\r": bridge?.submit(from: self); return true
            case "b": insertAtSelection("**"); return true
            case "i": insertAtSelection("*"); return true
            case "k": insertAtSelection("[["); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
#elseif os(iOS)
extension NativeJournalEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> JournalTextView {
        makeTextView(coordinator: context.coordinator)
    }

    func makeTextView(coordinator: Coordinator) -> JournalTextView {
        let view = JournalTextView()
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        view.alwaysBounceVertical = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.contentInsetAdjustmentBehavior = .never
        view.keyboardDismissMode = .interactive
        view.allowsEditingTextAttributes = false
        view.adjustsFontForContentSizeCategory = true
        view.load(text)
        coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: JournalTextView, context: Context) {
        context.coordinator.update(self, in: view, environment: context.environment)
    }

    static func dismantleUIView(_ view: JournalTextView, coordinator: Coordinator) {
        view.delegate = nil
        view.bridge = nil
    }
}

extension NativeJournalEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        (textView as? JournalTextView)?.inputChanged()
    }

    func textViewDidBeginEditing(_ textView: UITextView) { focusChanged(true) }

    func textViewDidEndEditing(_ textView: UITextView) {
        if let view = textView as? JournalTextView { textChanged(in: view) }
        focusChanged(false)
    }
}

final class JournalTextView: UITextView {
    weak var bridge: NativeJournalEditor.Coordinator?
    override var undoManager: UndoManager? { bridge?.history ?? super.undoManager }

    private var updatingMark = false
    private var dictationPlaceholders = Set<ObjectIdentifier>()
    var hasComposition: Bool { updatingMark || markedTextRange != nil || !dictationPlaceholders.isEmpty }
    var contents: String { text ?? "" }
    var hasFocus: Bool { isFirstResponder }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), bridge?.receiveMedia != nil, isEditable, !hasComposition {
            let types: [UTType] = [.image, .movie, .video, .quickTimeMovie, .mpeg4Movie]
            if UIPasteboard.general.hasImages || UIPasteboard.general.contains(pasteboardTypes: types.map(\.identifier)) {
                return true
            }
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        // Read providers only in response to the user's explicit Paste action.
        if bridge?.receiveMedia != nil, receiveMedia(from: UIPasteboard.general.itemProviders) { return }
        super.paste(sender)
    }

    func receiveMedia(from providers: [NSItemProvider]) -> Bool {
        guard let receive = bridge?.receiveMedia else { return false }
        let media = providers.compactMap { provider -> EditorMediaInput? in
            let types = provider.registeredContentTypes
            guard let type = types.first(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) })
                    ?? types.first(where: { $0.conforms(to: .image) }) else { return nil }
            return .provider(provider, type)
        }
        guard !media.isEmpty else { return false }
        if isEditable && !hasComposition { receive(media) }
        return true
    }

    func applyJournalAppearance(_ environment: EnvironmentValues) {
        let style: UIUserInterfaceStyle = environment.colorScheme == .dark ? .dark : .light
        if overrideUserInterfaceStyle != style { overrideUserInterfaceStyle = style }
    }

    func load(_ value: String) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: UIColor(Color.ink),
            .paragraphStyle: paragraph
        ]
        attributedText = NSAttributedString(string: value, attributes: attributes)
        selectedRange = NSRange(location: value.utf16.count, length: 0)
        typingAttributes = attributes
    }

    func setFocus(_ focused: Bool) {
        if focused != hasFocus {
            if focused { becomeFirstResponder() } else { resignFirstResponder() }
        }
    }

    func insertAtSelection(_ value: String) {
        guard !hasComposition else { return }
        if let caret = MarkdownEdit.topicExit(value, in: contents, selection: selectedRange) {
            selectedRange = caret
            scrollRangeToVisible(caret)
            return
        }
        guard let edit = MarkdownEdit.make(value, in: contents, selection: selectedRange) else { return }
        selectedRange = edit.range
        if edit.replacement.isEmpty { deleteBackward() } else { insertText(edit.replacement) }
        selectedRange = edit.selection
        scrollRangeToVisible(selectedRange)
        bridge?.textChanged(in: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { bridge?.scheduleUpdate(in: self) }
    }

    override func unmarkText() {
        updateMark { super.unmarkText() }
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        updateMark { super.setMarkedText(markedText, selectedRange: selectedRange) }
    }

    override func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        updateMark { super.setAttributedMarkedText(markedText, selectedRange: selectedRange) }
    }

    // UIKit inserts an attachment before it returns the pending dictation token.
    // Keep that attachment out of the draft, even during synchronous delegate calls.
    override var insertDictationResultPlaceholder: Any {
        updateMark {
            let token = super.insertDictationResultPlaceholder
            dictationPlaceholders.insert(ObjectIdentifier(token as AnyObject))
            return token
        }
    }

    override func removeDictationResultPlaceholder(_ placeholder: Any, willInsertResult: Bool) {
        updateMark {
            super.removeDictationResultPlaceholder(placeholder, willInsertResult: willInsertResult)
            dictationPlaceholders.remove(ObjectIdentifier(placeholder as AnyObject))
        }
    }

    func inputChanged() {
        // Deleting the placeholder manually can precede UIKit's removal callback.
        if !updatingMark, !dictationPlaceholders.isEmpty,
           !textStorage.containsAttachments(in: NSRange(location: 0, length: textStorage.length)) {
            dictationPlaceholders.removeAll()
        }
        bridge?.textChanged(in: self)
    }

    private func updateMark<Result>(_ change: () -> Result) -> Result {
        // Some keyboards send change callbacks before UIKit sets markedTextRange.
        let previous = updatingMark
        updatingMark = true
        let result = change()
        updatingMark = previous
        inputChanged()
        return result
    }

    override var keyCommands: [UIKeyCommand]? {
        let commands = [("\r", "保存记录"), ("b", "加粗"), ("i", "斜体"), ("k", "插入话题")]
        return (super.keyCommands ?? []) + commands.map { input, title in
            let command = UIKeyCommand(input: input, modifierFlags: .command, action: #selector(handleShortcut(_:)))
            command.discoverabilityTitle = title
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func handleShortcut(_ sender: UIKeyCommand) {
        switch sender.input {
        case "\r": bridge?.submit(from: self)
        case "b": insertAtSelection("**")
        case "i": insertAtSelection("*")
        case "k": insertAtSelection("[[")
        default: break
        }
    }
}
#endif
