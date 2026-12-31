import XCTest

#if DEBUG && targetEnvironment(simulator)
final class InsightFlowUITests: XCTestCase {
    @MainActor
    private func journal() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Isolate both the journal and the provider's keychain lookup. These
        // tests stop at review and never supply credentials or send requests.
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 12))
        return app
    }

    @MainActor
    private func post(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews.firstMatch
        editor.tap()
        editor.typeText(text)
        let save = app.buttons["save-entry"]
        save.tap()
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: false, timeout: 5))
    }

    @MainActor
    private func reveal(_ button: XCUIElement, in app: XCUIApplication) {
        // A narrow phone may put the action below the graph or the excerpt.
        for _ in 0..<3 {
            if button.waitForExistence(timeout: 2) && button.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(button.exists && button.isHittable)
    }

    @MainActor
    func testGraphReviewsOnlyFocusedSourcesAndRefocusesAfterSearch() {
        let app = journal()
        let first = "Plant peas [[Garden]] [[Seeds]]"
        let second = "Water sprouts [[Garden]] [[Seeds]] #daily"
        let other = "Sail at noon [[Harbour]] #tide"
        for note in [first, second, other] { post(note, in: app) }
        app.buttons["知识图谱"].tap()
        let insights = app.buttons["graph.insights"]
        reveal(insights, in: app)
        insights.tap()

        // The newest record is deliberately unrelated to the strongest pair.
        let count = app.staticTexts["待发送 · 2 条"]
        XCTAssertTrue(count.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts[first].exists)
        XCTAssertTrue(app.staticTexts[second].exists)
        XCTAssertFalse(app.staticTexts[other].exists)
        XCTAssertFalse(app.buttons["添加记录"].exists)
        XCTAssertTrue(app.buttons["设置 API 密钥"].exists)
        XCTAssertFalse(app.buttons["insight.send"].exists)

        let selection = app.buttons.matching(identifier: "insight.selection")
        XCTAssertEqual(selection.count, 2)
        reveal(selection.firstMatch, in: app)
        selection.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["待发送 · 1 条"].waitForExistence(timeout: 4))
        selection.firstMatch.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 4))
        app.buttons["关闭"].firstMatch.tap()

        let search = app.textFields["搜索主题"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Harbour")
        let refocus = app.buttons["以Harbour为中心"]
        XCTAssertTrue(refocus.waitForExistence(timeout: 5))
        refocus.tap()
        reveal(insights, in: app)
        insights.tap()
        XCTAssertTrue(app.staticTexts["待发送 · 1 条"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts[other].exists)
        XCTAssertFalse(app.staticTexts[first].exists)
        XCTAssertFalse(app.staticTexts[second].exists)
        XCTAssertFalse(app.buttons["insight.send"].exists)
    }

    @MainActor
    func testLongRecordReviewsFullSourceWithoutChangingDraftOrOriginal() {
        let app = journal()
        let tail = "Reached summit"
        let lines = (1...15).map { "Trail log \($0)" } + [tail]
        let source = lines.joined(separator: "\n")
        post(source, in: app)
        let editor = app.textViews.firstMatch
        let draft = "Remember to pack"
        editor.tap()
        editor.typeText(draft)
        let hide = app.buttons["收起键盘"]
        if hide.exists && hide.isHittable { hide.tap() }
        let organize = app.buttons["entry.organize-ai"]
        reveal(organize, in: app)
        let ending = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", tail)).firstMatch
        XCTAssertFalse(ending.exists, "The timeline should still be showing the ten-line excerpt")
        organize.tap()
        XCTAssertTrue(app.staticTexts["AI 整理"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["设置 API 密钥"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["insight.send"].exists)
        let fullText = app.buttons["查看全文"]
        reveal(fullText, in: app)
        fullText.tap()
        XCTAssertTrue(ending.waitForExistence(timeout: 6))
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(organize.waitForExistence(timeout: 5))

        // Verify persisted text, including all line breaks, through the editor.
        app.terminate()
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, draft)
        let edit = app.buttons["行内编辑"]
        reveal(edit, in: app)
        edit.tap()
        XCTAssertTrue(app.buttons["save-edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, source)
    }
}
#endif
