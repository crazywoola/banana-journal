import XCTest

final class JournalUITests: XCTestCase {
    @MainActor
    func testComposeEditRelaunchAndGraph() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This test uses a simulator-only isolated journal.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Morning walk")
        app.buttons["选择心情"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "平静")).firstMatch.tap()
        app.buttons["save-entry"].tap()
        XCTAssertTrue(app.staticTexts["Morning walk"].waitForExistence(timeout: 4))
        app.buttons["行内编辑"].tap()
        let inline = app.textViews.firstMatch
        XCTAssertTrue(inline.waitForExistence(timeout: 4))
        inline.typeText(" [[Garden]] #daily")
        let dismissKeyboard = app.buttons["收起键盘"]
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 4))
        dismissKeyboard.tap()
        XCTAssertTrue(app.buttons["save-edit"].exists)
        XCTAssertTrue((inline.value as? String)?.contains("Garden") == true)
        // Leave an edit uncommitted to check that it reopens with its original ID.
        app.buttons["预览 Markdown"].tap()
        app.buttons["继续编辑"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["save-edit"].waitForExistence(timeout: 6))
        XCTAssertTrue((inline.value as? String)?.contains("Garden") == true)
        app.buttons["save-edit"].tap()
        XCTAssertTrue(app.buttons["行内编辑"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.state, .runningForeground)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Garden")).firstMatch.waitForExistence(timeout: 6))
        app.buttons["搜索"].tap()
        let search = app.textFields["搜索记录"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("garden walk")
        XCTAssertTrue(app.buttons["行内编辑"].waitForExistence(timeout: 6))
        search.typeText(" nowhere")
        XCTAssertTrue(app.staticTexts["没有匹配的记录"].waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        app.buttons["设置与导入"].tap()
        app.buttons["数据库与搜索"].tap()
        let indexed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已索引 1 条")).firstMatch
        XCTAssertTrue(indexed.waitForExistence(timeout: 6))
        app.buttons["重建索引"].tap()
        XCTAssertTrue(indexed.waitForExistence(timeout: 6))
        app.buttons["关闭"].tap()
        app.buttons["知识图谱"].tap()
        XCTAssertTrue(app.buttons["返回日记"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.sheets.firstMatch.exists)
        let topic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Garden")).firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        topic.tap()
        XCTAssertTrue(app.staticTexts["Garden"].waitForExistence(timeout: 5))
        app.buttons["返回知识图谱"].tap()
        XCTAssertTrue(app.buttons["返回日记"].waitForExistence(timeout: 6))
        app.buttons["返回日记"].tap()
        // Return to the original timeline, not the topic header we just left.
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Garden")).firstMatch.exists)
        XCTAssertFalse(app.buttons["返回知识图谱"].exists)
        #endif
    }

    #if targetEnvironment(simulator)
    #if DEBUG
    @MainActor
    func testWorkspaceResetRequiresConfirmationAndPersistsAcrossRelaunches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // The app isolates storage and preferences by run ID only in debug simulators.
        // Keep this ID across launches without forcing the welcome screen.
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()

        let editor = app.textViews.firstMatch
        let save = app.buttons["save-entry"]
        let oldNote = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Old journal")).firstMatch
        let draft = "Unfinished thought"
        let reset = app.buttons["workspace.reset"]
        let confirmation = app.textFields["workspace.confirmation"]
        let erase = app.buttons["workspace.erase"]
        let welcome = app.buttons["先在本机使用"]

        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["写下第一条记录"].exists)
        editor.tap()
        editor.typeText("Old journal #garden")
        save.tap()
        XCTAssertTrue(oldNote.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText(draft)
        XCTAssertEqual(editor.value as? String, draft)

        app.buttons["设置与导入"].tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(erase.exists)
        XCTAssertFalse(erase.isEnabled)
        confirmation.tap()
        confirmation.typeText("RESETX")
        XCTAssertEqual(confirmation.value as? String, "RESETX")
        XCTAssertFalse(erase.isEnabled)
        app.buttons["返回设置"].tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()

        // Verify that cancelling left both the persisted note and the local draft intact.
        app.terminate()
        app.launch()
        XCTAssertTrue(oldNote.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, draft)
        app.buttons["设置与导入"].tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.tap()
        confirmation.typeText("RESET")
        XCTAssertTrue(erase.isEnabled)
        erase.tap()
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))

        app.terminate()
        app.launch()
        XCTAssertTrue(welcome.waitForExistence(timeout: 8))
        welcome.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertEqual(editor.value as? String ?? "", "")
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(app.staticTexts["写下第一条记录"].exists)
        XCTAssertFalse(oldNote.exists)
        XCTAssertFalse(app.buttons["行内编辑"].exists)
        app.buttons["知识图谱"].tap()
        XCTAssertTrue(app.staticTexts["还没有主题"].waitForExistence(timeout: 6))
        app.buttons["返回日记"].tap()

        let newNote = app.staticTexts["Fresh start"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Fresh start")
        save.tap()
        XCTAssertTrue(newNote.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(newNote.waitForExistence(timeout: 8))
        XCTAssertFalse(oldNote.exists)
        XCTAssertFalse(welcome.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "行内编辑").count, 1)
    }

    @MainActor
    private func openWeekReview(draft: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Walk #garden #park [[river]] [[trail]]")
        app.buttons["save-entry"].tap()
        if let draft {
            editor.tap()
            editor.typeText(draft)
            XCTAssertEqual(editor.value as? String, draft)
        }
        app.buttons["打开侧边栏"].tap()
        app.buttons["一周回顾"].tap()
        XCTAssertTrue(app.buttons["review.compose"].waitForExistence(timeout: 6))
        return app
    }

    @MainActor
    func testWeekReviewFourTopicsLayoutAndCompose() throws {
        let app = openWeekReview()
        let panel = app.descendants(matching: .any)["review.panel"].firstMatch
        let chart = app.descendants(matching: .any)["review.chart"].firstMatch
        let compose = app.buttons["review.compose"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertTrue(compose.isHittable)
        let footer = compose.frame
        // The accessibility container encloses its children, excluding padding.
        // Use the scroll viewport to verify the action is outside the document.
        let viewport = panel.scrollViews.firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 3))
        XCTAssertEqual(footer.minY - viewport.frame.maxY, 16, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let bottomGap = app.frame.maxY - footer.maxY
            XCTAssertGreaterThanOrEqual(bottomGap, 20)
            XCTAssertLessThanOrEqual(bottomGap, 80)
        }

        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'review.day.'"))
            .allElementsBoundByIndex
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(Set(days.map(\.identifier)).count, 7)
        let bounds = chart.frame.insetBy(dx: -1, dy: -1)
        for day in days {
            XCTAssertTrue(day.isHittable, day.identifier)
            XCTAssertTrue(bounds.contains(day.frame), day.identifier)
        }

        let names = ["garden", "park", "river", "trail"]
        for name in names {
            let topic = app.buttons["review.topic." + name]
            // Short phones can scroll the topics while the action stays in reach.
            if !topic.exists || !topic.isHittable || topic.frame.maxY > footer.minY {
                viewport.swipeUp()
            }
            XCTAssertTrue(topic.waitForExistence(timeout: 3) && topic.isHittable, name)
            XCTAssertLessThanOrEqual(topic.frame.maxY, footer.minY, name)
        }
        XCTAssertEqual(compose.frame.minY, footer.minY, accuracy: 1)
        XCTAssertTrue(compose.isHittable)
        compose.tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let text = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(text.hasPrefix("## 一周回顾 #周记"))
        for name in names { XCTAssertTrue(text.contains("[[\(name)]]")) }
        XCTAssertTrue(app.buttons["save-entry"].isEnabled)
    }

    @MainActor
    func testWeekReviewAppendsOutlineToExistingDraft() throws {
        let draft = "Keep this thought"
        let app = openWeekReview(draft: draft)
        let compose = app.buttons["review.compose"]
        XCTAssertTrue(compose.label.contains("草稿"))
        XCTAssertTrue(compose.isHittable)
        compose.tap()
        XCTAssertTrue(compose.waitForNonExistence(timeout: 5))
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let text = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(text.hasPrefix(draft + "\n\n## 一周回顾 #周记"))
        XCTAssertEqual(text.components(separatedBy: "## 一周回顾").count, 2)
        XCTAssertTrue(text.contains("[[trail]]"))
    }

    @MainActor
    func testCancelFolderSelectionAtWelcomeAndInSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launchEnvironment["JOURNAL_TEST_WELCOME"] = "1"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)"]
        app.launch()

        func openAndCancel() {
            let connect = app.buttons["连接已有文件夹"].firstMatch
            XCTAssertTrue(connect.waitForExistence(timeout: 10))
            connect.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 12))
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
            XCTAssertTrue(connect.waitForExistence(timeout: 5) && connect.isEnabled)
            XCTAssertFalse(app.buttons["立即同步"].exists)
        }

        openAndCancel()
        app.buttons["先在本机使用"].tap()
        app.buttons["设置与导入"].tap()
        app.buttons["iCloud 备份"].tap()
        openAndCancel()
    }
    #endif

    @MainActor
    func testWelcomeWritingAndPrivateInsights() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launchEnvironment["JOURNAL_TEST_WELCOME"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["先在本机使用"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Backups"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        app.buttons["先在本机使用"].tap()
        app.buttons["专注写作"].tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Read a book #quiet")
        app.buttons["放大字号"].tap()
        XCTAssertEqual(editor.value as? String, "Read a book #quiet")
        XCTAssertFalse(app.buttons["打开侧边栏"].exists)
        app.buttons["退出专注写作"].tap()
        XCTAssertEqual(editor.value as? String, "Read a book #quiet")
        app.buttons["save-entry"].tap()
        app.buttons["行内编辑"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "专注写作").count, 1)
        app.buttons["专注写作"].tap()
        XCTAssertTrue(app.buttons["退出专注写作"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textViews.firstMatch.value as? String, "Read a book #quiet")
        app.buttons["save-edit"].tap()
        app.buttons["整理建议"].tap()
        app.buttons["关联洞察"].tap()
        XCTAssertTrue(app.buttons["设置 API 密钥"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.buttons["insight.send"].exists)
        app.buttons["设置 API 密钥"].tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(secure.waitForExistence(timeout: 5))
        secure.tap()
        secure.typeText("sk-" + UUID().uuidString)
        app.buttons["保存密钥"].tap()
        XCTAssertTrue(app.buttons["insight.send"].waitForExistence(timeout: 5))
        // Never tap send. Remove this isolated fake credential before leaving.
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["设置与导入"].tap()
        app.buttons["关联洞察"].tap()
        app.buttons["移除密钥"].tap()
        app.buttons["移除密钥"].firstMatch.tap()
        XCTAssertTrue(app.buttons["iCloud 备份"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testProviderChoiceAndLocalCredentials() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("Morning light")
        app.buttons["save-entry"].tap()
        app.buttons["整理建议"].tap()
        app.buttons["关联洞察"].tap()
        let configure = app.buttons["设置 API 密钥"]
        XCTAssertTrue(configure.waitForExistence(timeout: 6))
        configure.tap()
        XCTAssertTrue(app.buttons["DeepSeek"].waitForExistence(timeout: 5))
        app.buttons["DeepSeek"].tap()
        let models = app.buttons["insight.models"].firstMatch
        XCTAssertTrue(models.waitForExistence(timeout: 4))
        models.tap()
        app.buttons["deepseek-v4-pro"].firstMatch.tap()
        let secure = app.secureTextFields.firstMatch
        secure.tap()
        secure.typeText("sk-" + UUID().uuidString)
        app.buttons["保存密钥"].tap()
        let send = app.buttons["insight.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.label.contains("DeepSeek"))
        // No requests. Switching providers must not reuse the other provider's key.
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["设置与导入"].tap()
        app.buttons["关联洞察"].tap()
        XCTAssertTrue(app.buttons["移除密钥"].waitForExistence(timeout: 5))
        let ownAI = app.staticTexts["insight.own-ai"]
        XCTAssertTrue(ownAI.waitForExistence(timeout: 4))
        XCTAssertTrue(ownAI.label.contains("Journals") && ownAI.label.contains("Markdown"))
        XCTAssertTrue(models.label.contains("deepseek-v4-pro"))
        app.buttons["OpenAI"].tap()
        XCTAssertFalse(app.buttons["移除密钥"].exists)
        XCTAssertFalse(app.buttons["获取模型"].isEnabled)
        app.buttons["DeepSeek"].tap()
        app.buttons["移除密钥"].tap()
        app.buttons["移除密钥"].firstMatch.tap()
        XCTAssertTrue(app.buttons["iCloud 备份"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testBulkTagTrashAndRestore() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Travel #island")
        app.buttons["save-entry"].tap()
        app.buttons["打开侧边栏"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "标签管理")).firstMatch.tap()
        let menu = app.buttons["topic-manage-island"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["返回日记"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        menu.tap()
        XCTAssertTrue(app.buttons["返回标签列表"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["返回日记"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Travel")).firstMatch
            .waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["topic-open-island"].exists)
        app.buttons["行内编辑"].tap()
        let inline = app.textViews.firstMatch
        XCTAssertTrue(inline.waitForExistence(timeout: 5))
        inline.typeText(" together")
        app.buttons["save-edit"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "together")).firstMatch
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["返回标签列表"].exists)
        app.buttons["返回标签列表"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["topic-actions"].tap()
        app.buttons["将关联记录移入回收站"].tap()
        app.alerts.buttons["移入回收站"].tap()
        XCTAssertTrue(app.buttons["返回日记"].waitForExistence(timeout: 6))
        XCTAssertFalse(menu.exists)
        app.buttons["返回日记"].tap()
        app.buttons["打开侧边栏"].tap()
        app.buttons["回收站"].tap()
        XCTAssertTrue(app.buttons["恢复记录"].waitForExistence(timeout: 6))
        app.buttons["恢复记录"].tap()
        XCTAssertTrue(app.staticTexts["回收站是空的"].waitForExistence(timeout: 6))
    }

    @MainActor
    private func revealTodoControl(_ control: XCUIElement, in app: XCUIApplication) {
        let sheet = app.descendants(matching: .any)["todo.editor"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // On a short display the time row can be below the calendar.
        if !control.waitForExistence(timeout: 1) || !control.isHittable {
            let scroll = sheet.scrollViews.firstMatch
            let viewport = scroll.exists ? scroll : sheet
            if control.exists && control.frame.midY < viewport.frame.minY {
                viewport.swipeDown()
            } else {
                viewport.swipeUp()
            }
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        XCTAssertTrue(control.isHittable)
    }

    @MainActor
    func testPendingTodoScheduleAndCompleteInPlace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("- [ ] Pack SCHEDULED: 2099-02-14 09:30\n- [ ] Water\n- [x] Sleep")
        app.buttons["save-entry"].tap()
        app.buttons["打开侧边栏"].tap()
        app.buttons["待办事项"].tap()
        XCTAssertTrue(app.staticTexts["Pack"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Water"].exists)
        XCTAssertFalse(app.staticTexts["Sleep"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "todo.complete").count, 2)
        let schedules = app.buttons.matching(identifier: "todo.schedule")
        let first = app.buttons.matching(identifier: "todo.complete").firstMatch
        let tomorrow = app.buttons["todo.tomorrow"]
        let hasTime = app.switches["todo.has-time"].firstMatch
        let time = app.descendants(matching: .any)["todo.time"].firstMatch
        schedules.element(boundBy: 1).tap()
        revealTodoControl(tomorrow, in: app)
        tomorrow.tap()
        revealTodoControl(hasTime, in: app)
        hasTime.tap()
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        app.buttons["todo.save"].tap()
        XCTAssertTrue(first.wait(for: \.label, toEqual: "标为完成，Water", timeout: 5))
        XCTAssertTrue((schedules.firstMatch.value as? String)?.contains(":") == true)

        schedules.firstMatch.tap()
        revealTodoControl(tomorrow, in: app)
        XCTAssertTrue(tomorrow.isSelected)
        app.buttons["todo.today"].tap()
        revealTodoControl(hasTime, in: app)
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        hasTime.tap()
        XCTAssertTrue(time.waitForNonExistence(timeout: 5))
        app.buttons["todo.save"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(schedules.firstMatch.value as? String, "今天")
        app.buttons.matching(identifier: "todo.source").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["关联日记"].waitForExistence(timeout: 5))
        app.buttons["关闭"].firstMatch.tap()
        first.tap()
        XCTAssertTrue(app.staticTexts["Water"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Pack"].exists)
        app.buttons["todo.schedule"].tap()
        revealTodoControl(app.buttons["todo.clear"], in: app)
        app.buttons["todo.clear"].tap()
        XCTAssertTrue(app.buttons["todo.schedule"].wait(for: \.label, toEqual: "安排日期", timeout: 5))
        first.tap()
        XCTAssertTrue(app.buttons["todo.compose"].waitForExistence(timeout: 5))
        app.buttons["返回日记"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "标为未完成").count, 3)
    }

    @MainActor
    func testTodoMonthChangeAndCancelPreservesMarkdown() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("- [ ] Reserve SCHEDULED: 2099-02-14 09:30")
        app.buttons["save-entry"].tap()
        app.buttons["打开侧边栏"].tap()
        app.buttons["待办事项"].tap()
        let schedule = app.buttons["todo.schedule"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        schedule.tap()
        let next = app.buttons["calendar.next"]
        revealTodoControl(next, in: app)
        if app.frame.height >= 740 {
            // February 2099 starts on Sunday. A complete six-week grid
            // ends on March 8 and must fit without dragging the sheet.
            let lastDay = app.buttons["calendar.day.2099-03-08"]
            let previousWeek = app.buttons["calendar.day.2099-03-01"]
            let time = app.switches["todo.has-time"].firstMatch
            XCTAssertTrue(lastDay.isHittable)
            // Floating sheets scale the whole grid. Compare rows in screen coordinates.
            XCTAssertEqual(lastDay.frame.height, previousWeek.frame.height, accuracy: 1)
            XCTAssertEqual(lastDay.frame.minY, previousWeek.frame.maxY, accuracy: 1)
            XCTAssertLessThanOrEqual(lastDay.frame.maxY, time.frame.minY - 12)
        }
        next.tap()
        let march = app.buttons["calendar.day.2099-03-14"]
        revealTodoControl(march, in: app)
        march.tap()
        app.buttons["todo.save"].tap()

        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        schedule.tap()
        revealTodoControl(march, in: app)
        XCTAssertTrue(march.isSelected)
        let tomorrow = app.buttons["todo.tomorrow"]
        revealTodoControl(tomorrow, in: app)
        tomorrow.tap()
        app.buttons["todo.cancel"].tap()
        XCTAssertTrue(app.buttons["返回日记"].waitForExistence(timeout: 5))
        app.buttons["返回日记"].tap()
        XCTAssertTrue(app.buttons["行内编辑"].waitForExistence(timeout: 5))
        app.buttons["行内编辑"].tap()
        XCTAssertTrue(app.buttons["save-edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "- [ ] Reserve SCHEDULED: 2099-03-14 09:30")
    }

    @MainActor
    func testDiscoveryKeepsDraftAndReviewsBeforeSending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        for line in ["Read outside #library", "Reading list #library"] {
            editor.tap()
            editor.typeText(line)
            app.buttons["save-entry"].tap()
        }
        editor.tap()
        editor.typeText("Unsaved thought")
        app.buttons["发现"].tap()
        let insight = app.buttons.matching(identifier: "discovery.insights").firstMatch
        XCTAssertTrue(insight.waitForExistence(timeout: 6))
        XCTAssertFalse(app.sheets.firstMatch.exists)
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "discovery.entry").count, 2)
        app.buttons.matching(identifier: "discovery.entry").firstMatch.tap()
        app.buttons["关闭"].firstMatch.tap()
        insight.tap()
        XCTAssertTrue(app.staticTexts["待发送 · 2 条"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["设置 API 密钥"].exists)
        XCTAssertFalse(app.buttons["insight.send"].exists)
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["返回日记"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertEqual(editor.value as? String, "Unsaved thought")
    }

    @MainActor
    func testOrganizeAndCompleteTask() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        editor.tap()
        editor.typeText("Book notes")
        app.buttons["save-entry"].tap()
        app.buttons["整理建议"].tap()
        let topic = app.textFields.firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        topic.tap()
        topic.typeText("Books")
        let next = app.textFields.element(boundBy: 1)
        next.tap()
        next.typeText("Finish chapter")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["标为完成"].waitForExistence(timeout: 5))
        app.buttons["标为完成"].tap()
        XCTAssertTrue(app.buttons["标为未完成"].waitForExistence(timeout: 5))
        app.buttons["打开侧边栏"].tap()
        app.buttons["一周回顾"].tap()
        XCTAssertTrue(app.buttons["review.compose"].waitForExistence(timeout: 6))
        app.buttons["review.compose"].tap()
        XCTAssertTrue(app.buttons["save-entry"].waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("[[Books]]") == true)
    }
    #endif
}
