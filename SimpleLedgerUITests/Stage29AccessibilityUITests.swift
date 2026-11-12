import XCTest

/// Delivery checks use only an explicit UUID store, isolated settings and the
/// existing deterministic parser. They do not contact OpenAI or open user data.
final class Stage29AccessibilityUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testLongChineseOriginalRemainsCompleteAndUnpostedAcrossRestart() throws {
        let app = isolatedApp()
        app.launch()
        let memo = """
        交付长文开头：今天上午坐公交去学校，交通卡扣了1块25。中午和同学一起吃饭，我承担10新元，银行卡一共支付20新元，另10新元是帮同学垫付。
        下午买了一杯饮料花2新元，用的是现金；晚饭使用人民币付款，我确认折合新加坡元8元，不能因此扣我的新加坡银行卡。家里另外转了500新元生活费到银行卡。
        昨天我从银行卡取了50新元现金，这只是自己的账户之间移动资金。还有一次给交通卡充值20新元，不是乘车消费。朋友今天归还10新元垫付款，不算我的个人收入。
        先完整保存这些备忘，等我有空再主动转录并逐笔核对。这里保留中文、逗号、引号“需要确认”、换行和表情🍚；不要把尚未确认的候选当成正式交易。交付长文末尾。
        """
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertEqual(input.label, "记录内容")
        input.tap()
        input.typeText(memo)
        XCTAssertEqual(input.value as? String, memo)
        dismissKeyboard(app)
        tapVisible(app.buttons["rawEntrySave"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["rawEntrySave"].isEnabled)

        openHistory(app)
        let row = app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains(memo))
        XCTAssertTrue(row.label.contains("未转录"))
        XCTAssertEqual(app.staticTexts["rawEntryHistoryCount"].label, "共 1 条记录")
        let originalLabel = row.label
        assertHorizontalBounds(row, in: app)
        capture("Stage29 long Chinese history", app)
        tapVisible(app.buttons["rawEntryTranscribeSingle"].firstMatch, in: app, performTap: false)
        capture("Stage29 long Chinese history end", app)

        app.terminate()
        app.launch()
        openHistory(app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, originalLabel)
        app.segmentedControls["rawEntryHistoryFilter"].buttons["待确认"].tap()
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.staticTexts["还没有记账记录"].waitForExistence(timeout: 5))
        app.buttons["ledgerSummary"].tap()
        let expense = app.descendants(matching: .any)["summaryExpense"]
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        XCTAssertEqual(expense.value as? String, "SGD 0.00")
    }

    @MainActor
    func testLargestAccessibilityTextKeepsCoreControlsReachable() throws {
        let app = isolatedApp()
        app.launch()
        let heading = app.staticTexts["homeTitle"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        let regularHeight = heading.frame.height
        XCTAssertGreaterThan(regularHeight, 0)
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(heading.frame.height, regularHeight * 1.25,
                             "The accessibility text override must visibly take effect.")
        XCTAssertFalse(app.navigationBars.buttons["历史记录"].exists,
                       "History moved from the toolbar to the home bar.")
        for title in ["账本", "账户", "设置"] {
            let button = app.navigationBars.buttons[title]
            XCTAssertEqual(button.label, title)
            assertVisibleBounds(button, in: app)
        }
        capture("Stage29 maximum accessibility text home", app)
        // Native toolbar accessibility frames can describe the visible button
        // rather than its entire touch region. Use the platform's hit-region
        // audit, not an invented minimum for AX frame dimensions. No issue is
        // suppressed. This is not a claim of full VoiceOver verification.
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        for title in ["账本", "账户", "设置"] {
            let button = app.navigationBars.buttons[title]
            assertVisibleBounds(button, in: app)
            button.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        }
        openHistory(app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        let manual = app.buttons["homeManualEntryButton"]
        XCTAssertEqual(manual.label, "手动记账")
        // At accessibility sizes the button sits in the content flow below the
        // history button instead of floating over other controls.
        tapVisible(manual, in: app, performTap: false)
        XCTAssertGreaterThan(manual.frame.minY, app.buttons["homeHistoryButton"].frame.maxY)
        capture("Home maximum accessibility text inline manual entry", app)

        let input = app.descendants(matching: .any)["transactionInput"]
        tapVisible(input, in: app)
        let memo = "大字体验收：今天午饭5.8新元，饮料2新元，先保存原文，再主动转录并确认。"
        input.typeText(memo)
        XCTAssertEqual(input.value as? String, memo)
        dismissKeyboard(app)
        tapVisible(app.buttons["rawEntrySave"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 5))
        openHistory(app)
        let row = app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains(memo))
        assertHorizontalBounds(row, in: app)
        capture("Stage29 maximum accessibility text history", app)
        tapVisible(app.buttons["rawEntryTranscribeSingle"].firstMatch, in: app)
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: filter)
        waitForExpectations(timeout: 10)
        filter.buttons["待确认"].tap()
        XCTAssertTrue(filter.buttons["待确认"].isSelected)
        tapVisible(app.buttons["rawEntryViewCandidates"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["待确认候选"].waitForExistence(timeout: 5))
        // Approve and save-and-exit stay in the navigation bar; add candidate sits at the list bottom.
        assertVisibleBounds(app.navigationBars.buttons["candidateApprove"], in: app)
        assertVisibleBounds(app.navigationBars.buttons["candidateSaveAndExit"], in: app)
        tapVisible(app.buttons["candidateAdd"], in: app, performTap: false)
        capture("Stage29 maximum accessibility text candidate controls", app)
        tapVisible(app.buttons["candidateEdit0"], in: app)
        XCTAssertTrue(app.navigationBars["编辑候选"].waitForExistence(timeout: 5))
        tapVisible(app.textFields["candidateDescription"], in: app, performTap: false)
        XCTAssertEqual(app.textFields["candidateDescription"].value as? String, "Stage22 午饭候选")
        assertVisibleBounds(app.buttons["candidateSave"], in: app)
        app.buttons["candidateCancelEdit"].tap()
        app.navigationBars.buttons["candidateSaveAndExit"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.staticTexts["还没有记账记录"].waitForExistence(timeout: 5))
        tapVisible(app.buttons["ledgerSummary"], in: app)
        let datePicker = app.datePickers["summaryDate"]
        tapVisible(datePicker, in: app, performTap: false)
        assertVisibleBounds(app.staticTexts["summaryDateLabel"], in: app)
        XCTAssertEqual(datePicker.pickerWheels.count, 3)
        for wheel in datePicker.pickerWheels.allElementsBoundByIndex {
            assertVisibleBounds(wheel, in: app)
        }
        capture("Stage29 maximum accessibility text date selection", app)
        let dayWheel = datePicker.pickerWheels.element(boundBy: 2)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let today = calendar.startOfDay(for: .now)
        let day = calendar.component(.day, from: today)
        let adjacentDate = calendar.date(byAdding: .day, value: day == 1 ? 1 : -1, to: today)!
        dayWheel.adjust(toPickerWheelValue: "\(calendar.component(.day, from: adjacentDate))日")
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = "yyyy年M月d日"
        let periodTitle = app.staticTexts["summaryPeriodTitle"]
        tapVisible(periodTitle, in: app, performTap: false)
        XCTAssertEqual(periodTitle.label, formatter.string(from: adjacentDate))
        let expense = app.descendants(matching: .any)["summaryExpense"]
        tapVisible(expense, in: app, performTap: false)
        XCTAssertEqual(expense.label, "个人支出")
        XCTAssertEqual(expense.value as? String, "SGD 0.00")
        capture("Stage29 maximum accessibility text summary", app)
    }

    @MainActor
    private func isolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage07-empty-ledger-test", "-stage14-account-test",
                               "-stage20-settings-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE20_SETTINGS_ID"] = UUID().uuidString
        return app
    }

    @MainActor
    private func openHistory(_ app: XCUIApplication) {
        let button = app.buttons["homeHistoryButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        tapVisible(button, in: app)
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication, performTap: Bool = true) {
        for _ in 0..<18 {
            if element.exists && element.isHittable && verticallyVisible(element, in: app) { break }
            app.swipeUp()
        }
        if !(element.exists && element.isHittable && verticallyVisible(element, in: app)) {
            for _ in 0..<18 {
                if element.exists && element.isHittable && verticallyVisible(element, in: app) { break }
                app.swipeDown()
            }
        }
        assertVisibleBounds(element, in: app)
        if performTap { element.tap() }
    }

    @MainActor
    private func verticallyVisible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let bounds = app.windows.firstMatch.frame
        return element.frame.minY >= bounds.minY && element.frame.maxY <= bounds.maxY
    }

    /// Right after typing, the keyboard toolbar can ignore an early tap (seen at the largest text size),
    /// leaving the keyboard over the save button. Retry until the keyboard is actually gone.
    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        for _ in 0..<4 {
            if app.keyboards.count == 0 { return }
            let done = app.toolbars.buttons["完成"].firstMatch
            if done.exists && done.isHittable { done.tap() }
            _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 2)
        }
        XCTAssertEqual(app.keyboards.count, 0, "键盘未能收起")
    }

    @MainActor
    private func assertVisibleBounds(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.exists && element.isHittable)
        assertHorizontalBounds(element, in: app)
        XCTAssertTrue(verticallyVisible(element, in: app))
        XCTAssertGreaterThan(element.frame.height, 0)
    }

    @MainActor
    private func assertHorizontalBounds(_ element: XCUIElement, in app: XCUIApplication) {
        let bounds = app.windows.firstMatch.frame
        XCTAssertGreaterThan(element.frame.width, 0)
        XCTAssertGreaterThanOrEqual(element.frame.minX, bounds.minX - 1)
        XCTAssertLessThanOrEqual(element.frame.maxX, bounds.maxX + 1)
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
