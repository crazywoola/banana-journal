import XCTest

#if DEBUG && targetEnvironment(simulator)
final class SubpageUITests: XCTestCase {
    @MainActor
    private func journal(_ note: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(note)
        let save = app.buttons["save-entry"]
        save.tap()
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        return app
    }

    @MainActor
    private func open(_ title: String, in app: XCUIApplication) {
        app.buttons["打开侧边栏"].tap()
        let destination = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
    }

    @MainActor
    func testStarredDraftSearchAndEmptyCollection() {
        let app = journal("Morning clouds")
        app.buttons["星标"].tap()
        let editor = app.textViews.firstMatch
        editor.tap()
        editor.typeText("Draft in progress")
        open("星标记录", in: app)
        let compose = app.buttons["写一条记录"]
        XCTAssertTrue(compose.waitForExistence(timeout: 5))
        XCTAssertFalse(editor.exists)
        XCTAssertTrue(app.staticTexts["Morning clouds"].isHittable)
        compose.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Draft in progress")
        app.buttons["收起草稿"].tap()
        app.buttons["搜索"].tap()
        let search = app.textFields["搜索记录"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("forest")
        XCTAssertTrue(app.staticTexts["没有匹配的记录"].waitForExistence(timeout: 5))
        app.buttons["清除筛选"].tap()
        let unstar = app.buttons["取消星标"]
        XCTAssertTrue(unstar.waitForExistence(timeout: 5))
        unstar.tap()
        XCTAssertTrue(app.staticTexts["还没有星标记录"].waitForExistence(timeout: 5))
        app.buttons["查看全部记录"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Draft in progress")
    }

    @MainActor
    func testTopicGraphReturnsToDetailAndFilteredList() {
        let app = journal("Evening walk #island #sunset")
        open("标签管理", in: app)
        let search = app.textFields["topic-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("island")
        let topic = app.buttons["topic-manage-island"]
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        topic.tap()
        let graph = app.buttons["topic-graph"]
        XCTAssertTrue(graph.waitForExistence(timeout: 5))
        graph.tap()
        let back = app.buttons["返回标签管理"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        back.tap()
        XCTAssertTrue(graph.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["返回标签列表"].exists)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.50))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.51)))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "island")
        XCTAssertFalse(app.buttons["topic-manage-sunset"].exists)
        app.buttons["返回日记"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSearchTodosAndClearWithoutChangingMarkdown() {
        let app = journal("- [ ] Buy tea\n- [ ] Mail letter")
        open("待办事项", in: app)
        let search = app.textFields["todo.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("tea")
        let tasks = app.buttons.matching(identifier: "todo.complete")
        XCTAssertEqual(tasks.count, 1)
        XCTAssertTrue(tasks.firstMatch.label.contains("Buy tea"))
        search.typeText("pots")
        XCTAssertTrue(app.staticTexts["没有匹配的待办"].waitForExistence(timeout: 5))
        app.buttons["显示全部"].tap()
        XCTAssertEqual(tasks.count, 2)
        app.buttons["返回日记"].tap()
        XCTAssertTrue(app.buttons["行内编辑"].waitForExistence(timeout: 5))
        app.buttons["行内编辑"].tap()
        XCTAssertTrue(app.buttons["save-edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews.firstMatch.value as? String, "- [ ] Buy tea\n- [ ] Mail letter")
    }
}
#endif
