import XCTest

#if DEBUG && targetEnvironment(simulator)
final class RoamUITests: XCTestCase {
    @MainActor
    private func roam(note: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        if let note {
            editor.tap()
            editor.typeText(note)
            app.buttons["save-entry"].tap()
            XCTAssertTrue(app.buttons["行内编辑"].waitForExistence(timeout: 5))
        }
        app.buttons["打开侧边栏"].tap()
        let destination = app.buttons["漫游"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
        XCTAssertTrue(app.buttons["roam.almanac"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func capture(_ title: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testAlmanacAndReply() {
        let app = roam(note: "Gulls on the beach")
        let month = app.buttons["almanac.month.1"]
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        capture("almanac", in: app)
        app.buttons["almanac.today"].tap()
        let open = app.buttons["almanac.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        if !open.isHittable { app.swipeUp() }
        open.tap()
        XCTAssertTrue(app.staticTexts["Gulls on the beach"].waitForExistence(timeout: 5))
        app.buttons["返回漫游"].tap()
        app.buttons["roam.letter"].tap()
        let reply = app.buttons["letter.reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        capture("letter", in: app)
        reply.tap()
        let reference = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", ".md#bj-"),
                                                   object: app.textViews.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [reference], timeout: 5), .completed)
    }

    @MainActor
    func testSketchBecomesPhoto() {
        let app = roam()
        app.buttons["roam.sketch"].tap()
        let canvas = app.descendants(matching: .any)["sketch.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let save = app.buttons["sketch.save"]
        XCTAssertFalse(save.isEnabled)
        let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.55))
        let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.36))
        a.press(forDuration: 0.1, thenDragTo: b)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.buttons["sketch.undo"].tap()
        XCTAssertFalse(save.isEnabled)
        app.buttons["sketch.redo"].tap()
        XCTAssertTrue(save.isEnabled)
        app.buttons["roam.filmroll"].tap()
        XCTAssertFalse(app.buttons["filmroll.open"].exists)
        app.buttons["roam.sketch"].tap()
        XCTAssertTrue(save.isEnabled)
        capture("sketch", in: app)
        save.tap()
        XCTAssertTrue(app.staticTexts["画笺已存入今天的日记"].waitForExistence(timeout: 6))
        app.buttons["roam.filmroll"].tap()
        let photo = app.buttons["filmroll.open"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 6))
        capture("filmroll", in: app)
        app.buttons["filmroll.videos"].tap()
        XCTAssertTrue(photo.wait(for: \.exists, toEqual: false, timeout: 4))
        app.buttons["filmroll.photos"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
    }

    @MainActor
    func testCollectionSurvivesRelaunch() {
        let app = roam(note: "Shells by the sea")
        app.buttons["roam.collections"].tap()
        app.buttons["collections.new"].tap()
        let name = app.textFields["collections.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Beach")
        let keyword = app.textFields["collections.keyword"]
        keyword.tap()
        keyword.typeText("Shells")
        app.buttons["collections.save"].tap()
        XCTAssertTrue(app.buttons["collections.edit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["collections.entry"].firstMatch.waitForExistence(timeout: 6))
        capture("collections", in: app)
        app.terminate()
        app.launch()
        app.buttons["打开侧边栏"].tap()
        app.buttons["漫游"].tap()
        app.buttons["roam.collections"].tap()
        XCTAssertTrue(app.buttons["collections.edit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["collections.entry"].firstMatch.waitForExistence(timeout: 6))
    }
}
#endif
