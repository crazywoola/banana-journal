import SwiftUI
import UniformTypeIdentifiers

// Run with Scripts/test-editor.sh. Direct AppKit calls in an unshown window
// exercise the real text view without sending events to other applications.
@MainActor
func runTests() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    var draft = "前🍌后"
    var writes = [String]()
    var focused = true
    var composing = false
    var insertion: String?
    var submissions = 0
    var openedTopic: String?
    var openedReference: UUID?
    var editor = NativeJournalEditor(
        text: Binding(get: { draft }, set: { draft = $0; writes.append($0) }),
        focused: Binding(get: { focused }, set: { focused = $0 }),
        isComposing: Binding(get: { composing }, set: { composing = $0 }),
        insertion: Binding(get: { insertion }, set: { insertion = $0 }),
        onOpenTopic: { openedTopic = $0 },
        onOpenReference: { openedReference = $0 },
        onSubmit: { submissions += 1 }
    )
    let coordinator = editor.makeCoordinator()
    let scroll = editor.makeScrollView(coordinator: coordinator)
    scroll.scrollerStyle = .legacy
    let view = scroll.documentView as! JournalTextView
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 130),
                          styleMask: .titled, backing: .buffered, defer: true)
    final class Feed: NSView { override var isFlipped: Bool { true } }
    let feed = NSScrollView()
    window.contentView = feed
    let page = Feed(frame: NSRect(x: 0, y: 0, width: 400, height: 800))
    feed.documentView = page
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 130)
    page.addSubview(scroll)

    var passed = 0
    func check(_ ok: Bool, _ message: String, line: Int = #line) {
        guard ok else {
            print("\(#filePath):\(line): error: \(message)")
            exit(EXIT_FAILURE)
        }
        passed += 1
    }

    var environment = EnvironmentValues()
    func update() { coordinator.update(editor, in: view, environment: environment) }
    func checkPalette(_ scheme: ColorScheme) {
        environment.colorScheme = scheme
        update()
        let appearance = view.effectiveAppearance
        check(appearance.bestMatch(from: [.darkAqua, .aqua]) == (scheme == .dark ? .darkAqua : .aqua),
              "Native editor follows the app appearance")
        appearance.performAsCurrentDrawingAppearance {
            let ink = view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            func matches(_ color: NSColor?, _ token: Color) -> Bool {
                guard let rgb = color?.usingColorSpace(.sRGB) else { return false }
                let actual = Color(nsColor: rgb).resolve(in: environment)
                let expected = token.resolve(in: environment)
                return abs(actual.red - expected.red) < 0.001 && abs(actual.green - expected.green) < 0.001
                    && abs(actual.blue - expected.blue) < 0.001 && actual.opacity > 0.99
            }
            check(matches(ink, .ink) && matches(view.insertionPointColor, .leaf), "Text and caret use app colors")
        }
    }
    func settle(line: Int = #line, until ready: () -> Bool = { true }) {
        // Native insertions run asynchronously. Wait for their event's undo group
        // to close before issuing the next input, even when the main queue is busy.
        var drained = false
        DispatchQueue.main.async { drained = true }
        let deadline = Date(timeIntervalSinceNow: 3)
        while !drained || coordinator.history.groupingLevel != 0 || !ready() {
            guard Date() < deadline else {
                check(false, "Timed out waiting for editor layout or undo group", line: line)
                return
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
    }
    func command(_ key: String) -> Bool {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
        )!
        return view.performKeyEquivalent(with: event)
    }

    let current = NSRange(location: NSNotFound, length: 0)
    func mark(_ input: String) {
        view.setMarkedText(input, selectedRange: NSRange(location: input.utf16.count, length: 0),
                           replacementRange: current)
    }

    update()
    settle()
    check(view.string == draft && view.hasFocus, "Load and focus")
    checkPalette(.light)
    view.setSelectedRange(NSRange(location: 3, length: 0))
    mark("hou")
    check(composing && draft == "前🍌后", "A phonetic candidate must stay out of the draft")
    checkPalette(.dark)
    check(view.string == "前🍌hou后" && view.selectedRange().location == 6, "Redraw preserves composition")
    check(command("\r") && submissions == 0, "Do not submit while composing")
    check(command("b") && view.string == "前🍌hou后", "Do not format a marked range")
    check(command("k") && view.string == "前🍌hou后" && composing, "Do not insert a topic while composing")
    view.insertText("猴", replacementRange: current)
    check(!composing && draft == "前🍌猴后", "Commit Chinese candidate")
    checkPalette(.light)
    mark("ki")
    mark("")
    check(!composing && draft == "前🍌猴后", "Cancel composition")
    mark("ki")
    view.unmarkText()
    check(!composing && draft == "前🍌猴ki后", "Commit via unmarkText")

    view.setSelectedRange(NSRange(location: 1, length: 2))
    insertion = "☀️"
    update()
    update()
    settle()
    check(draft == "前☀️猴ki后" && insertion == nil && view.selectedRange().location == 3,
          "Consume a toolbar insertion once and replace the selected emoji")
    view.insertNewline(nil)
    settle()
    check(draft == "前☀️\n猴ki后" && submissions == 0, "Return inserts a newline")

    func history(_ action: String, _ expected: String, line: Int = #line) {
        let performed = view.tryToPerform(Selector(action), with: nil)
        settle()
        check(performed && draft == expected && view.string == draft, "\(action) should restore \(expected)", line: line)
    }
    history("undo:", "前☀️猴ki后")
    history("redo:", "前☀️\n猴ki后")
    check(command("\r") && submissions == 1, "Command-Return submits")
    draft = ""
    update()
    settle()
    check(view.string.isEmpty && view.undoManager?.canUndo == false, "New draft has its own undo history")
    view.insertText("test", replacementRange: current)
    check(draft == "test", "Type after submission")

    draft = "🍌 ancien\nfrançais"
    update()
    check(view.font?.pointSize == 16, "Default system font")
    view.setSelectedRange(NSRange(location: 3, length: 6))
    writes.removeAll()
    mark("とうきょう")
    view.setMarkedText("東京", selectedRange: NSRange(location: 0, length: 2), replacementRange: current)
    let before = view.font
    editor.fontSize = 21
    editor.fontDesign = .serif
    update()
    check(view.font == before && composing && writes.isEmpty, "Defer font changes during conversion")
    check(command("i") && view.selectedRange() == NSRange(location: 3, length: 2), "Respect selected segment")
    view.unmarkText()
    check(writes == ["🍌 東京\nfrançais"], "Japanese conversion should not publish an intermediate deletion")
    let caret = view.selectedRange()
    update()
    settle()
    check(view.font?.pointSize == 21 && view.selectedRange() == caret, "Apply writing font without moving caret")
    history("undo:", "🍌 ancien\nfrançais")
    history("redo:", "🍌 東京\nfrançais")
    editor.fontSize = nil
    editor.fontDesign = .default

    draft = "Café"
    update()
    view.setSelectedRange(NSRange(location: 3, length: 1))
    view.insertText("e\u{301}", replacementRange: current)
    update()
    check(draft.utf8.elementsEqual("Cafe\u{301}".utf8) && view.selectedRange().location == 5,
          "Combining accents keep the native UTF-16 offset")
    let sentence = " «\u{a0}C’est l’été\u{202f}!\u{a0}»\nEnglish — 中文。"
    view.insertText(sentence, replacementRange: current)
    check(draft == "Café" + sentence, "French punctuation, non-breaking spaces and multilingual text")
    let phrase = NSTextAlternatives(primaryString: "听写结果", alternativeStrings: ["听写结论"])
    let result = NSAttributedString(string: phrase.primaryString, attributes: [.textAlternatives: phrase])
    view.insertText(result, replacementRange: current)
    check(draft == "Café" + sentence + "听写结果", "Keep only the primary text of a dictation result")

    // Two bars enclose a selection. Adjacent bars indicate an insertion point.
    func parse(_ example: String) -> (String, NSRange) {
        let parts = example.components(separatedBy: "|")
        precondition(parts.count == 3)
        return (parts.joined(), NSRange(location: parts[0].utf16.count, length: parts[1].utf16.count))
    }
    func format(_ token: String, _ before: String, _ after: String, line: Int = #line) {
        let (input, range) = parse(before)
        let (expected, selection) = parse(after)
        draft = input
        update()
        view.setSelectedRange(range)
        if token.hasPrefix("⌘") {
            check(command(String(token.dropFirst())), "Unhandled shortcut \(token)", line: line)
        } else {
            view.insertAtSelection(token)
        }
        check(draft == expected && view.string == draft && view.selectedRange() == selection,
              "\(token) on \(before) produced \(draft.debugDescription) \(view.selectedRange()), expected \(after)",
              line: line)
    }

    format("⌘b", "||", "**||**")
    format("**", "**||**", "||")
    format("⌘b", "|🍌好|啊", "**|🍌好|**啊")
    format("⌘i", "**|🍌好|**啊", "***|🍌好|***啊")
    format("*", "***|🍌好|***啊", "**|🍌好|**啊")
    format("**", "|**🍌好**|啊", "|🍌好|啊")
    format("[[", "🍌|好|啊", "🍌[[|好|]]啊")
    format("[[", "🍌[[|好|]]啊", "🍌|好|啊")
    format("⌘k", "前🍌||后", "前🍌[[||]]后")
    format("⌘k", "前🍌[[||]]后", "前🍌||后")
    format("⌘k", "前🍌[[東京||]]后", "前🍌[[東京]]||后")
    format("[[", "[[阅读/书籍||]]", "[[阅读/书籍]]||")
    format("[[", "上一行[[旧\n普通||]]", "上一行[[旧\n普通[[||]]]]")
    format("~~", "|abc|", "~~|abc|~~")
    format("`", "|abc|", "`|abc|`")
    format("#", "abc||", "abc #||")
    format("#", "|今天|", "#|今天|")
    format("# ", "测||试", "# 测||试")
    format("- [ ] ", "# 测||试", "- [ ] 测||试")
    format("- [ ] ", "- [ ] 测||试", "测||试")
    format("> ", "> abc\n||", "> abc\n> ||")
    format("- ", "|one\ntwo\n|three", "- |one\n- two\n|three")
    format("- ", "o|ne\r\ntwo|\r\nthree", "- o|ne\r\n- two|\r\nthree")
    format("- [ ] ", "|a\n\tb\nc|", "- [ ] |a\n\t- [ ] b\n- [ ] c|")
    format("- [ ] ", "|- [x] ok\ntodo|", "- [x] |ok\n- [ ] todo|")
    format("- [ ] ", "||", "- [ ] ||")
    format("- [ ] ", "- [ ] ||", "||")
    format("**", "|正文|", "**|正文|**")
    settle()
    history("undo:", "正文")
    history("redo:", "**正文**")

    draft = "🍌 #计划 [[東京|旅行]] [站点](https://example.org) https://example.com。"
    update()
    settle()
    let source = draft as NSString
    func destination(_ part: String) -> EditorLink.Target? {
        EditorLink.at(source.range(of: part).location, in: source)?.target
    }
    check(destination("计划") == .topic("计划"), "Tag target")
    check(destination("旅行") == .topic("東京"), "Wiki alias")
    check(destination("站点") == .web(URL(string: "https://example.org")!), "Markdown URL")
    check(destination("example.com") == .web(URL(string: "https://example.com")!), "Web URL")
    check(destination("。") == nil && EditorLink.at(1, in: "`#literal`") == nil, "Skip punctuation and code")
    check(EditorLink.at(2, in: "[打开](file:///tmp/test)") == nil, "No local or custom schemes")
    let longURL = "https://example.org/" + String(repeating: "a", count: 1500)
    check(EditorLink.at(10, in: longURL as NSString) == nil, "Never open a clipped destination")
    let index = source.range(of: "计划").location
    let rect = view.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
    let point = NSPoint(x: rect.midX, y: rect.midY)
    let hit = view.link(at: point)
    check(hit?.target == .topic("计划"), "Hit test the rendered text")
    let selection = view.selectedRange()
    let storage = view.attributedString().copy() as! NSAttributedString
    view.highlight(hit)
    func isHighlighted() -> Bool {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: index) else {
            return view.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: index,
                                                         effectiveRange: nil) != nil
        }
        var shaded = false
        layout.enumerateRenderingAttributes(from: location, reverse: false) { _, attributes, _ in
            shaded = attributes[.backgroundColor] != nil
            return false
        }
        return shaded
    }
    check(isHighlighted(), "Apply a temporary highlight to the link")
    check(view.attributedString() == storage && view.selectedRange() == selection &&
          view.undoManager?.canUndo == false && view.string == draft, "Hover does not edit or select text")
    let click = NSEvent.mouseEvent(with: .leftMouseDown, location: window.convertPoint(fromScreen: point),
        modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1)!
    view.mouseDown(with: click)
    check(openedTopic == "计划" && !isHighlighted() && view.selectedRange() == selection, "Command-click opens topic")
    view.highlight(hit)
    mark("hou")
    check(!isHighlighted() && view.link(at: point) == nil && view.string.hasSuffix("hou"),
          "Suspend link handling during composition")
    mark("")
    settle()
    let previous = draft
    view.insertText("new", replacementRange: current)
    settle()
    view.highlight(hit)
    history("undo:", previous)
    check(!isHighlighted(), "Undo clears a potentially stale link")

    let target = UUID()
    let reference = "[↗ 2026-03-09 10:20](2026-03-09.md#bj-\(target))"
    format(reference, "|🍌測試|後", "🍌測試\(reference)||後")
    format(reference, "很好!||", "很好! \(reference)||")
    check(EditorLink.at(1, in: reference as NSString)?.target == .entry(target), "Resolve a reference locally")
    check(EditorLink.at(2, in: "!\(reference)" as NSString) == nil, "Skip a Markdown image")
    check(EditorLink.at(2, in: "\u{60}\(reference)\u{60}" as NSString) == nil, "Skip an inline code example")
    draft = reference
    update()
    settle()
    let anchorRect = view.firstRect(forCharacterRange: NSRange(location: 4, length: 1), actualRange: nil)
    let anchorPoint = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
    let previousSelection = view.selectedRange()
    let openReference = NSEvent.mouseEvent(with: .leftMouseDown, location: window.convertPoint(fromScreen: anchorPoint),
        modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
        eventNumber: 2, clickCount: 1, pressure: 1)!
    view.mouseDown(with: openReference)
    check(openedReference == target && view.selectedRange() == previousSelection, "Command-click preserves the draft")

    // Exercise the native Paste entry point on an isolated, disposable board.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let png = Data([0x89, 0x50, 0x4e, 0x47])
    var received = [EditorMediaInput]()
    editor.onMedia = { received.append(contentsOf: $0) }
    update()
    check(view.acceptableDragTypes.contains(.fileURL), "Register Finder drops")
    check(board.setData(png, forType: .png) && view.readSelection(from: board), "Accept pasted screenshot")
    if case let .image(bytes, type) = received.first {
        check(type == .png && bytes == png, "Pass original clipboard bytes")
    } else { check(false, "Expected a clipboard image") }
    check(view.selectedRange() == previousSelection && draft == reference && view.string == reference,
          "Media paste preserves the draft and selection")
    mark("pin")
    _ = view.readSelection(from: board, type: .png)
    check(received.count == 1 && composing && draft == reference, "Do not paste media into an IME candidate")
    mark("")
    settle()
    let paths = ["png", "mov"].map { URL.temporaryDirectory.appending(path: UUID().uuidString + "." + $0) }
    let items = paths.map { url in
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        return item
    }
    board.clearContents()
    received.removeAll()
    check(board.writeObjects(items) && view.readSelection(from: board), "Accept pasted Finder files")
    let sources = received.compactMap { item -> URL? in
        if case let .file(url) = item { return url }
        return nil
    }
    check(sources == paths && draft == reference, "Keep image and movie URLs in order and out of the text")

    // AppKit can apply the delta on the next display tick, after the main
    // queue drains. Wait for layout without repeating the original event.
    func wheel() {
        let editorY = scroll.contentView.bounds.minY
        let feedY = feed.contentView.bounds.minY
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                            wheel1: -3, wheel2: 0, wheel3: 0)!
        view.scrollWheel(with: NSEvent(cgEvent: event)!)
        settle { scroll.contentView.bounds.minY > editorY || feed.contentView.bounds.minY > feedY }
    }
    draft = String(repeating: "长文 🍌\n", count: 45)
    update()
    settle()
    check(!scroll.hasVerticalScroller && !scroll.hasHorizontalScroller &&
          scroll.contentSize.width == scroll.bounds.width, "No legacy scroller or reserved gutter")
    let end = NSRange(location: draft.utf16.count, length: 0)
    view.setSelectedRange(end)
    view.scrollRangeToVisible(NSRange(location: 0, length: 0))
    settle { scroll.contentView.bounds.minY == 0 && view.bounds.height > scroll.contentSize.height }
    let top = scroll.contentView.bounds.minY
    check(top == 0 && feed.contentView.bounds.minY == 0 && view.bounds.height > scroll.contentSize.height,
          "Long draft and feed start at the top before scrolling")
    wheel()
    check(scroll.contentView.bounds.minY > top && feed.contentView.bounds.minY == 0,
          "Long drafts keep native wheel scrolling")
    let afterWheel = scroll.contentView.bounds.minY
    view.scrollRangeToVisible(end)
    settle { scroll.contentView.bounds.minY > afterWheel }
    check(scroll.contentView.bounds.minY > afterWheel && view.hasFocus && view.selectedRange() == end,
          "Reveal the end of a long draft without changing focus or selection")
    draft = "短句"
    update()
    settle { view.bounds.height <= scroll.contentSize.height }
    wheel()
    check(feed.contentView.bounds.minY > 0 && scroll.contentView.bounds.minY == 0,
          "Short drafts pass the wheel to the feed")

    focused = false
    update()
    settle()
    check(!view.hasFocus, "Resign first responder")

    // Quick capture starts focused. Test with SwiftUI state so a missed
    // binding subscription cannot be hidden by a manual update().
    struct EmptyCapture: View {
        @State var text = ""
        @State var focused = true
        @State var composing = false
        @State var insertion: String?
        let ready: (Binding<String?>) -> Void

        var body: some View {
            NativeJournalEditor(text: $text, focused: $focused, isComposing: $composing,
                                insertion: $insertion, onSubmit: {})
                .onAppear { ready($insertion) }
        }
    }
    var toolbar: Binding<String?>?
    let host = NSHostingView(rootView: EmptyCapture { toolbar = $0 })
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    settle { toolbar != nil && window.firstResponder is JournalTextView }
    let capture = window.firstResponder as! JournalTextView
    toolbar?.wrappedValue = "[["
    settle {
        host.layoutSubtreeIfNeeded()
        return capture.string == "[[]]"
    }
    check(capture.selectedRange() == NSRange(location: 2, length: 0) && toolbar?.wrappedValue == nil,
          "First toolbar tap in an empty, automatically focused editor")
    print("macOS native editor: \(passed) checks passed")
}

MainActor.assumeIsolated { runTests() }
