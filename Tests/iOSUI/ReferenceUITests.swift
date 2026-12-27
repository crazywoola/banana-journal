import XCTest

#if targetEnvironment(simulator) && DEBUG
final class ReferenceUITests: XCTestCase {
    @MainActor
    func testReferencePickerAndBacklinks() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Coastal walk")
        app.buttons["save-entry"].tap()
        XCTAssertTrue(app.staticTexts["Coastal walk"].waitForExistence(timeout: 6))
        editor.tap()
        editor.typeText("Tomorrow ")
        app.buttons["引用日记"].tap()
        let search = app.textFields["reference.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Coast")
        let target = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Coastal walk")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        target.tap()
        let inserted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "Tomorrow", ".md#bj-"),
            object: editor
        )
        XCTAssertEqual(XCTWaiter.wait(for: [inserted], timeout: 6), .completed)
        app.buttons["save-entry"].tap()
        let outgoing = app.buttons["reference.outgoing"]
        let incoming = app.buttons["reference.incoming"]
        XCTAssertTrue(outgoing.waitForExistence(timeout: 6))
        XCTAssertTrue(incoming.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(outgoing.waitForExistence(timeout: 8))
        outgoing.tap()
        XCTAssertTrue(app.staticTexts["关联日记"].waitForExistence(timeout: 6))
        let linked = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Tomorrow")).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 6))
        linked.tap()
        let previous = app.buttons["返回上一条"]
        XCTAssertTrue(previous.waitForExistence(timeout: 6))
        previous.tap()
        XCTAssertTrue(linked.waitForExistence(timeout: 6))
        app.buttons["关闭"].tap()
        XCTAssertTrue(incoming.waitForExistence(timeout: 6))
        incoming.tap()
        XCTAssertTrue(app.staticTexts["关联日记"].waitForExistence(timeout: 6))
        app.buttons["关闭"].tap()
        XCTAssertTrue(outgoing.waitForExistence(timeout: 6))
    }
}
#endif
