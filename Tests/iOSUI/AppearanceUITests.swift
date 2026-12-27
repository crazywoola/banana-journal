import XCTest

#if targetEnvironment(simulator) && DEBUG
final class AppearanceUITests: XCTestCase {
    @MainActor
    func testAppearanceAndInput() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()

        let settings = app.buttons["设置与导入"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let choices = ["system", "light", "dark"].map { app.buttons["appearance." + $0] }
        XCTAssertTrue(choices[0].waitForExistence(timeout: 5))
        let initial = try XCTUnwrap(choices.first { $0.isSelected })
        defer { if initial.isHittable && !initial.isSelected { initial.tap() } }
        for choice in choices.reversed() {
            XCTAssertTrue(choice.isHittable)
            XCTAssertEqual(choice.frame.width, choices[0].frame.width, accuracy: 1)
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            XCTAssertEqual(choices.filter(\.isSelected).count, 1)
            let preview = XCTAttachment(screenshot: app.screenshot())
            preview.name = choice.identifier
            preview.lifetime = .keepAlways
            add(preview)
        }
        initial.tap()
        app.buttons["关联洞察"].tap()
        let credential = app.secureTextFields.firstMatch
        XCTAssertTrue(credential.waitForExistence(timeout: 5))
        credential.tap()
        let form = XCTAttachment(screenshot: app.screenshot())
        form.name = "Focused empty credential field"
        form.lifetime = .keepAlways
        add(form)
        XCTAssertFalse(app.buttons["获取模型"].isEnabled)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(app.buttons["数据库与搜索"].waitForExistence(timeout: 5))
    }
}
#endif
