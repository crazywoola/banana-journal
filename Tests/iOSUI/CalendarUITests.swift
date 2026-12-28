import XCTest

#if targetEnvironment(simulator) && DEBUG
final class CalendarUITests: XCTestCase {
    @MainActor
    func testSidebarCalendarPreservesTopicsAndNavigation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launchArguments += ["-topicsOpen", "YES"]
        app.launch()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Evening walk #garden")
        app.buttons["save-entry"].tap()

        let sidebar = app.buttons["打开侧边栏"]
        let picker = app.buttons["sidebar.calendar"]
        let topics = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "常用主题")).firstMatch
        let garden = app.buttons["garden"]
        let rows = [app.buttons["星标记录"], app.buttons["一周回顾"], topics, picker, garden]
        sidebar.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(topics.value as? String, "已展开")
        XCTAssertTrue(garden.isHittable)
        let frames = rows.map(\.frame)

        picker.tap()
        XCTAssertTrue(app.buttons["calendar.today"].waitForExistence(timeout: 5))
        // Choose a different date in this month, away from the popover edges.
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let number = calendar.component(.day, from: now) == 12 ? 13 : 12
        let key = String(format: "%04d-%02d-%02d", calendar.component(.year, from: now),
                         calendar.component(.month, from: now), number)
        let date = app.buttons["calendar.day." + key]
        XCTAssertTrue(date.isHittable)
        date.tap()
        XCTAssertTrue(app.buttons["返回全部"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar.open"].label.contains("\(number)日"))

        sidebar.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["calendar.today"].exists)
        XCTAssertEqual(topics.value as? String, "已展开")
        for (row, before) in zip(rows, frames) {
            XCTAssertTrue(row.isHittable)
            let after = row.frame
            XCTAssertEqual(after.minY, before.minY, accuracy: 1, row.label)
            XCTAssertEqual(after.height, before.height, accuracy: 1, row.label)
        }

        app.buttons["关闭"].tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        app.buttons["设置与导入"].tap()
        let version = app.descendants(matching: .any)["settings.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        let display = version.label + " " + (version.value as? String ?? "")
        XCTAssertNotNil(display.range(of: #"[0-9]+\.[0-9]+(\.[0-9]+)?"#, options: .regularExpression))
        let check = app.buttons["settings.check-updates"]
        XCTAssertTrue(check.exists)
        if !check.isHittable { app.buttons["iCloud 备份"].swipeUp() }
        XCTAssertTrue(check.isHittable)
        XCTAssertFalse(app.buttons["下载 Mac 版"].exists)
        XCTAssertFalse(app.switches["自动检查更新"].exists)
    }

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
        capture("今天有记录")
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
        capture("选中上月最后一天")
        app.buttons["calendar.next"].tap()
        XCTAssertTrue(day(today).waitForExistence(timeout: 5))
        app.buttons["calendar.previous"].tap()
        XCTAssertTrue(day(previous).waitForExistence(timeout: 5))
        goToday.tap()
        XCTAssertTrue(app.staticTexts["Morning coffee"].waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(day(today).waitForExistence(timeout: 5))
        XCTAssertTrue(day(today).isSelected)
        capture("选中有记录的今天")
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
        capture("横屏日历")
        XCTAssertTrue(goToday.isHittable)

        // Exercise the sixth row on every run. A short sheet can still scroll
        // to the final date without shrinking the tap target or showing a rail.
        var month = first
        for _ in 0..<12 {
            let next = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: month))
            let last = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: next))
            let offset = (calendar.component(.weekday, from: month) + 5) % 7
            if offset + calendar.component(.day, from: last) > 35 {
                let lastDay = day(last)
                if !lastDay.exists || !lastDay.isHittable { day(month).swipeUp() }
                XCTAssertTrue(lastDay.waitForExistence(timeout: 5))
                XCTAssertTrue(lastDay.isHittable)
                XCTAssertGreaterThanOrEqual(lastDay.frame.height, 43)
                capture("横屏日历第六行")
                lastDay.tap()
                XCTAssertTrue(open.waitForExistence(timeout: 5))
                return
            }
            app.buttons["calendar.next"].tap()
            XCTAssertTrue(day(next).waitForExistence(timeout: 5))
            month = next
        }
        XCTFail("未能找到包含六行日期的月份")
    }
}
#endif
