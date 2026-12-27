import XCTest

#if targetEnvironment(simulator) && DEBUG
final class CalendarUITests: XCTestCase {
    @MainActor
    func testCalendarGridAndMonthNavigation() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        device.orientation = .portrait
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let today = Date()
        let first = try XCTUnwrap(calendar.dateInterval(of: .month, for: today)?.start)
        let previous = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: first))
        let firstMonday = (9 - calendar.component(.weekday, from: first)) % 7
        let open = app.buttons["calendar.open"]
        let goToday = app.buttons["calendar.today"]

        func day(_ date: Date) -> XCUIElement {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            return app.buttons["calendar.day." + key]
        }

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }

        XCTAssertTrue(open.waitForExistence(timeout: 12))
        let editor = app.textViews.firstMatch
        editor.tap()
        editor.typeText("Morning coffee")
        app.buttons["save-entry"].tap()
        XCTAssertTrue(app.staticTexts["Morning coffee"].waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(goToday.waitForExistence(timeout: 5))
        capture("Calendar · Today with a journal entry")
        XCTAssertTrue(day(today).isHittable)

        // A complete Monday–Sunday row plus the following Monday, even in February.
        var cells: [CGRect] = []
        for index in 0...7 {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: firstMonday + index, to: first))
            let button = day(date)
            XCTAssertTrue(button.isHittable)
            cells.append(button.frame)
        }
        let start = cells[0]
        let stride = (cells[6].midX - start.midX) / 6
        XCTAssertGreaterThanOrEqual(start.height, 43)
        XCTAssertGreaterThanOrEqual(start.width, 38)
        for (index, cell) in cells.enumerated() {
            XCTAssertEqual(cell.height, start.height, accuracy: 1)
            XCTAssertEqual(cell.width, start.width, accuracy: 1)
            XCTAssertEqual(cell.midX, start.midX + CGFloat(index % 7) * stride, accuracy: 1)
            if index < 7 { XCTAssertEqual(cell.midY, start.midY, accuracy: 1) }
            if (1...6).contains(index) { XCTAssertGreaterThanOrEqual(cell.minX, cells[index - 1].maxX - 1) }
        }
        XCTAssertGreaterThanOrEqual(cells[7].minY, start.maxY - 1)

        app.buttons["calendar.previous"].tap()
        XCTAssertTrue(day(previous).waitForExistence(timeout: 5))
        day(previous).tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(day(previous).waitForExistence(timeout: 5))
        XCTAssertTrue(day(previous).isSelected)
        capture("Calendar · Last day of previous month selected")
        app.buttons["calendar.next"].tap()
        XCTAssertTrue(day(today).waitForExistence(timeout: 5))
        app.buttons["calendar.previous"].tap()
        XCTAssertTrue(day(previous).waitForExistence(timeout: 5))
        goToday.tap()
        XCTAssertTrue(app.staticTexts["Morning coffee"].waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(day(today).waitForExistence(timeout: 5))
        XCTAssertTrue(day(today).isSelected)
        capture("Calendar · Today selected with a journal entry")
        goToday.tap()
        XCTAssertTrue(app.staticTexts["Morning coffee"].waitForExistence(timeout: 5))

        // Relaunch in the target orientation so a simulated tap cannot land
        // on the date's previous position while the window is rotating.
        app.terminate()
        device.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        open.tap()
        XCTAssertTrue(goToday.waitForExistence(timeout: 5))
        capture("Calendar · Landscape")
        XCTAssertTrue(goToday.isHittable)
        goToday.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }
}
#endif
