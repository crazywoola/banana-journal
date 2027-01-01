import SwiftUI
import UniformTypeIdentifiers

// Run inside an already booted simulator. Drive UIKit's text-input callbacks
// without opening a window, recording audio, or changing keyboard settings.
@MainActor
func runTests() {
    var draft = "前🍌后"
    var writes = [String]()
    var composing = false
    var submissions = 0
    var editor = NativeJournalEditor(
        text: Binding(get: { draft }, set: { draft = $0; writes.append($0) }),
        focused: .constant(false),
        isComposing: Binding(get: { composing }, set: { composing = $0 }),
        insertion: .constant(nil),
        onSubmit: { submissions += 1 }
    )
    let coordinator = editor.makeCoordinator()
    let view = editor.makeTextView(coordinator: coordinator)
    view.frame = CGRect(x: 0, y: 0, width: 320, height: 100)

    var passed = 0
    func check(_ ok: Bool, _ message: String, line: Int = #line) {
        guard ok else {
            print("\(#filePath):\(line): error: \(message)")
            print("Draft \(draft.debugDescription), view \(view.contents.debugDescription), selection \(view.selectedRange), composing \(composing)")
            exit(EXIT_FAILURE)
        }
        passed += 1
    }
    var environment = EnvironmentValues()
    func update() { coordinator.update(editor, in: view, environment: environment) }
    func checkPalette(_ scheme: ColorScheme) {
        environment.colorScheme = scheme
        update()
        let style = view.overrideUserInterfaceStyle
        check(style == (scheme == .dark ? .dark : .light), "Native editor follows the app appearance")
        // An unattached view has no window to supply its trait collection.
        let traits = UITraitCollection(userInterfaceStyle: style)
        func matches(_ color: UIColor?, _ token: Color) -> Bool {
            guard let resolved = color?.resolvedColor(with: traits) else { return false }
            let actual = Color(uiColor: resolved).resolve(in: environment)
            let expected = token.resolve(in: environment)
            return abs(actual.red - expected.red) < 0.001 && abs(actual.green - expected.green) < 0.001
                && abs(actual.blue - expected.blue) < 0.001 && actual.opacity > 0.99
        }
        let ink = view.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        check(matches(ink, .ink) && matches(view.tintColor, .leaf), "Text and caret use app colors")
    }
    func caret(_ offset: Int) -> NSRange { NSRange(location: offset, length: 0) }
    func mark(_ input: String) { view.setMarkedText(input, selectedRange: caret(input.utf16.count)) }
    func command(_ key: String) {
        let shortcut = view.keyCommands?.first { $0.input == key && $0.modifierFlags == .command }
        guard let shortcut else { check(false, "Missing shortcut \(key)"); return }
        _ = view.perform(shortcut.action, with: shortcut)
    }

    check(view.isScrollEnabled && !view.showsVerticalScrollIndicator && !view.showsHorizontalScrollIndicator,
          "Scroll long drafts without editor indicators")
    check(!view.alwaysBounceVertical && view.keyboardDismissMode == .interactive,
          "Short drafts avoid vertical bounce and retain interactive keyboard dismissal")
    let initial = draft
    draft = String(repeating: "长文 🍌\n", count: 45)
    update()
    view.layoutIfNeeded()
    let end = caret(draft.utf16.count)
    view.setContentOffset(CGPoint(x: 0, y: 80), animated: false)
    check(view.contentSize.height > view.bounds.height && view.contentOffset.y > 0 && view.selectedRange == end,
          "Overflowing text scrolls without losing the caret")
    draft = initial
    checkPalette(.light)
    view.selectedRange = caret(3)
    mark("h")
    mark("hou")
    let originalFont = view.font
    editor.fontSize = 22
    editor.fontDesign = .serif
    checkPalette(.dark)
    update()
    check(composing && writes.isEmpty && view.contents == "前🍌hou后", "Redraw preserves pending pinyin")
    check(view.font == originalFont && view.selectedRange == caret(6), "Defer font changes while composing")
    command("\r")
    command("b")
    command("k")
    check(submissions == 0 && view.contents == "前🍌hou后", "Block submit and formatting during composition")
    view.insertText("猴")
    check(!composing && writes == ["前🍌猴后"], "Commit Chinese candidate once")
    checkPalette(.light)
    let size = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 22)).pointSize
    check(view.font?.pointSize == size && view.selectedRange == caret(4), "Apply font after conversion without moving caret")
    mark("ki")
    mark("")
    check(!composing && draft == "前🍌猴后", "Cancel composition")

    draft = ""
    update()
    writes.removeAll()
    mark("きょうははれ")
    let segment = NSRange(location: 2, length: 1)
    view.setAttributedMarkedText(NSAttributedString(string: "今日は晴れ"), selectedRange: segment)
    update()
    check(composing && writes.isEmpty && view.selectedRange == segment, "Preserve Japanese conversion segment")
    view.unmarkText()
    check(!composing && writes == ["今日は晴れ"], "Commit Japanese text on unmark")
    view.selectedRange = caret(draft.utf16.count)
    view.insertText("\nHello, caf")
    mark("e\u{301}")
    view.unmarkText()
    check(draft.utf8.elementsEqual(view.contents.utf8), "Match native spelling of the decomposed accent")
    view.insertText(" 👨‍👩‍👧‍👦!")
    check(draft == "今日は晴れ\nHello, café 👨‍👩‍👧‍👦!" && submissions == 0, "Multiline, accent and emoji")
    view.selectedRange = (draft as NSString).range(of: "👨‍👩‍👧‍👦")
    let emoji = view.selectedRange
    editor.fontDesign = .rounded
    update()
    check(view.selectedRange == emoji, "Changing font preserves a multi-scalar selection")
    command("b")
    check(draft.hasSuffix("**👨‍👩‍👧‍👦**!") && view.selectedRange.length == emoji.length, "Wrap emoji in bold")
    view.insertAtSelection("**")
    check(draft.hasSuffix(" 👨‍👩‍👧‍👦!") && view.selectedRange == emoji, "Toggle bold off")
    view.selectedRange = NSRange(location: 0, length: draft.utf16.count)
    view.insertAtSelection("- [ ] ")
    check(draft == "- [ ] 今日は晴れ\n- [ ] Hello, café 👨‍👩‍👧‍👦!", "Format multiple lines")

    draft = "前🍌后"
    update()
    view.selectedRange = caret(3)
    command("k")
    check(draft == "前🍌[[]]后" && view.selectedRange == caret(5), "Place the caret between topic brackets")
    mark("yue")
    command("k")
    check(composing && draft == "前🍌[[]]后", "Keep active topic conversion intact")
    view.insertText("月")
    let beforeExit = writes.count
    view.insertAtSelection("[[")
    check(draft == "前🍌[[月]]后" && view.selectedRange == caret(8) && writes.count == beforeExit,
          "Exit a topic without overwriting text or publishing an edit")
    view.selectedRange = (draft as NSString).range(of: "月")
    command("k")
    check(draft == "前🍌月后" && view.selectedRange == NSRange(location: 3, length: 1), "Unwrap selection")
    view.insertAtSelection("[[")
    check(draft == "前🍌[[月]]后" && view.selectedRange == NSRange(location: 5, length: 1), "Wrap selection")

    draft = "café"
    update()
    view.selectedRange = NSRange(location: 3, length: 1)
    view.insertText("e\u{301}")
    update()
    check(draft.utf8.elementsEqual("cafe\u{301}".utf8) && view.selectedRange == caret(5),
          "Replacing é with its decomposed form updates the bytes and caret")
    let punctuation = "，«\u{202F}C’est déjà l’été\u{202F}!\u{202F}» — 好呀…"
    view.insertText(punctuation)
    update()
    check(draft.utf8.elementsEqual(("cafe\u{301}" + punctuation).utf8), "Preserve French punctuation and narrow spaces")

    draft = "今天"
    update()
    writes.removeAll()
    let cancelled = view.insertDictationResultPlaceholder
    update()
    command("\r")
    check(composing && submissions == 0 && writes.isEmpty, "Do not save pending dictation")
    view.removeDictationResultPlaceholder(cancelled, willInsertResult: false)
    check(!composing && view.contents == draft && writes.isEmpty, "Cancel dictation without draft changes")
    let pending = view.insertDictationResultPlaceholder
    view.removeDictationResultPlaceholder(pending, willInsertResult: true)
    // UITextView receives the recognized phrase through UIKeyInput.
    view.insertText("语音记录")
    check(!composing && writes == ["今天语音记录"], "Publish only the recognized phrase")
    let deleted = view.insertDictationResultPlaceholder
    view.deleteBackward()
    check(!composing && view.contents == draft, "Deleting the placeholder releases the editor")
    view.removeDictationResultPlaceholder(deleted, willInsertResult: false)
    view.insertText("。")
    command("\r")
    check(submissions == 1 && draft == "今天语音记录。", "Resume typing and submit after dictation")

    var received = [EditorMediaInput]()
    editor.onMedia = { received.append(contentsOf: $0) }
    update()
    let photo = NSItemProvider(item: NSData(), typeIdentifier: UTType.png.identifier)
    let video = NSItemProvider(item: NSData(), typeIdentifier: UTType.mpeg4Movie.identifier)
    let text = NSItemProvider(object: "测试" as NSString)
    let selection = view.selectedRange
    check(!view.receiveMedia(from: [text]), "Leave text paste to UIKit")
    check(view.receiveMedia(from: [photo, video]) && received.count == 2, "Recognize photo and video providers")
    check(view.selectedRange == selection && view.contents == draft && draft == "今天语音记录。",
          "Keep caret and text when pasting media")
    mark("pin")
    check(view.receiveMedia(from: [photo]) && received.count == 2 && composing && draft == "今天语音记录。",
          "Do not paste media into an IME candidate")
    print("iOS native editor: \(passed) checks passed")
}

MainActor.assumeIsolated { runTests() }
