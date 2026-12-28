import XCTest

#if targetEnvironment(simulator) && DEBUG
final class MediaUITests: XCTestCase {
    @MainActor
    func testLibraryExportPresentsNamedZIP() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["设置与导入"].waitForExistence(timeout: 12))
        app.buttons["设置与导入"].tap()
        app.buttons["日记与迁移"].tap()
        app.buttons["导出整库 ZIP"].tap()
        // A missing suggested filename crashes the system export bridge before
        // this field appears. Never save into the simulator's real Files folder.
        let name = app.textFields["DOCPicker.filenameTextField"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        XCTAssertTrue((name.value as? String)?.hasPrefix("BananaJournal") == true)
    }

    @MainActor
    func testCardPreviewDoesNotChangeOriginal() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["add-media"].exists)
        editor.tap()
        editor.typeText("Evening walk")
        app.buttons["save-entry"].tap()
        let actions = app.buttons["更多操作"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
        actions.tap()
        let share = app.buttons["entry.share-card"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        let preview = app.descendants(matching: .any)["memo-card.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        app.buttons["memo-card.style.ink"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        app.buttons["memo-card.edit"].tap()
        let copy = app.textViews["memo-card.text"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        copy.typeText(" on the bridge")
        app.buttons["memo-card.done"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["memo-card.save"].isEnabled)
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.staticTexts["Evening walk"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "on the bridge")).firstMatch.exists)
    }
}
#endif
