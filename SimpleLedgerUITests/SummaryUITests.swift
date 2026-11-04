import XCTest

/// Each test owns a UUID-selected disk store. No production ledger is read,
/// seeded or cleared; relaunches reuse only this test's store.
final class SummaryUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testEmptyDayMonthAndPreviousDayShowExplicitDatesAndZeroes() {
        let app = launchIsolatedApp()
        openSummary(app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertTrue(app.segmentedControls["summaryPeriod"].buttons["每日"].isSelected)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, dateTitle(.now, month: false))

        selectPeriod("每月", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, dateTitle(.now, month: true))
        selectPeriod("每年", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, formattedDate(.now, format: "yyyy年"))
        selectPeriod("自定义", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertTrue(app.datePickers["summaryStartDate"].exists)
        XCTAssertTrue(app.datePickers["summaryEndDate"].exists)
        scrollToTop(app)
        app.buttons["summaryYesterday"].tap()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        XCTAssertTrue(app.segmentedControls["summaryPeriod"].buttons["每日"].isSelected)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, dateTitle(yesterday, month: false))
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)

        app.buttons["summaryToday"].tap()
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, dateTitle(.now, month: false))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage 19 empty daily summary"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testSummaryIncludesRMBAndRefreshesAfterEditsDeletionAndRelaunch() {
        let app = launchIsolatedApp()
        createTransaction(app, description: "Summary RMB meal", amount: "8.00", rmb: true)
        createTransaction(app, description: "Summary unspecified meal", amount: "2.00")
        createTransaction(app, description: "Summary income", amount: "20.00", income: true)
        openSummary(app)
        assertTotals(app, expense: "10.00", income: "20.00", net: "10.00", count: 2)
        assertValue(app, id: "summaryExpenseCategory-meal", value: "SGD 10.00")
        assertValue(app, id: "summaryIncomeCategory-familyTransfer", value: "SGD 20.00")
        selectPeriod("每月", in: app)
        assertTotals(app, expense: "10.00", income: "20.00", net: "10.00", count: 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage 19 monthly summary and counts"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        for period in ["每年", "自定义"] {
            selectPeriod(period, in: app)
            assertTotals(app, expense: "10.00", income: "20.00", net: "10.00", count: 2)
            assertValue(app, id: "summaryIncomeCount", value: "1 笔")
            assertValue(app, id: "summaryPersonalCount", value: "3 笔")
            let rangeScreenshot = XCTAttachment(screenshot: app.screenshot())
            rangeScreenshot.name = "Stage 19 \(period) summary"
            rangeScreenshot.lifetime = .keepAlways
            add(rangeScreenshot)
            assertValue(app, id: "summaryExpenseCategory-meal", value: "SGD 10.00")
            assertValue(app, id: "summaryIncomeCategory-familyTransfer", value: "SGD 20.00")
        }

        backToLedger(app)
        openRecord(app, description: "Summary RMB meal")
        replace(app, field: app.textFields["manualAmount"], with: "9.00")
        dismissKeyboard(app)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        openSummaryFromLedger(app)
        assertTotals(app, expense: "11.00", income: "20.00", net: "9.00", count: 2)
        assertValue(app, id: "summaryExpenseCategory-meal", value: "SGD 11.00")

        backToLedger(app)
        openRecord(app, description: "Summary RMB meal")
        let delete = app.buttons["deleteTransaction"]
        for _ in 0..<3 {
            if delete.isHittable { break }
            app.swipeUp()
        }
        delete.tap()
        let confirm = app.buttons.matching(identifier: "confirmDeleteTransaction").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        openSummaryFromLedger(app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)

        app.terminate()
        app.launch()
        openSummary(app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
        selectPeriod("每月", in: app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
        for period in ["每年", "自定义"] {
            selectPeriod(period, in: app)
            assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
            assertValue(app, id: "summaryIncomeCount", value: "1 笔")
            assertValue(app, id: "summaryPersonalCount", value: "2 笔")
        }
    }

    @MainActor
    func testCustomDatePickersRejectReversedRangeAndIncludeSelectedEndpoint() {
        let app = launchIsolatedApp()
        createTransaction(app, description: "Custom endpoint expense", amount: "5.80", rmb: true)
        openSummary(app)
        selectPeriod("自定义", in: app)
        assertTotals(app, expense: "5.80", income: "0.00", net: "-5.80", count: 1)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let today = calendar.startOfDay(for: .now)
        // Stay in the displayed month so this checks actual date selection,
        // without relying on locale-specific month navigation controls.
        let hasEarlierDay = calendar.component(.day, from: today) > 1
        let adjacent = calendar.date(byAdding: .day, value: hasEarlierDay ? -1 : 1, to: today)!
        let firstPicker = hasEarlierDay ? "summaryEndDate" : "summaryStartDate"
        let secondPicker = hasEarlierDay ? "summaryStartDate" : "summaryEndDate"
        chooseDate(adjacent, pickerID: firstPicker, in: app)
        XCTAssertTrue(app.staticTexts["结束日期不能早于开始日期。"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "summaryExpense").firstMatch.exists)

        chooseDate(adjacent, pickerID: secondPicker, in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertFalse(app.staticTexts["结束日期不能早于开始日期。"].exists)

        // Today's transaction is exactly on the selected end (or start) date.
        chooseDate(today, pickerID: firstPicker, in: app)
        assertTotals(app, expense: "5.80", income: "0.00", net: "-5.80", count: 1)
        assertValue(app, id: "summaryIncomeCount", value: "0 笔")
        assertValue(app, id: "summaryPersonalCount", value: "1 笔")
        // Both selected endpoints equal today; the full day remains included.
        chooseDate(today, pickerID: secondPicker, in: app)
        assertTotals(app, expense: "5.80", income: "0.00", net: "-5.80", count: 1)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage 19 custom inclusive date summary"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func scrollToTop(_ app: XCUIApplication) {
        let control = app.segmentedControls["summaryPeriod"]
        for _ in 0..<5 {
            // A partially clipped segmented control can report isHittable.
            // Require its entire frame below the navigation bar before tapping.
            if control.exists && control.frame.minY > app.navigationBars.firstMatch.frame.maxY
                && control.frame.maxY < app.frame.maxY && control.isHittable { return }
            app.swipeDown()
        }
        XCTAssertTrue(control.isHittable)
        XCTAssertGreaterThan(control.frame.minY, app.navigationBars.firstMatch.frame.maxY)
    }

    @MainActor
    private func selectPeriod(_ title: String, in app: XCUIApplication) {
        scrollToTop(app)
        let button = app.segmentedControls["summaryPeriod"].buttons[title]
        button.tap()
        XCTAssertTrue(button.isSelected, "汇总范围应实际切换为\(title)")
    }

    @MainActor
    private func chooseDate(_ date: Date, pickerID: String, in app: XCUIApplication) {
        scrollToTop(app)
        let picker = app.datePickers[pickerID]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let labels = ["yyyy年M月d日", "M月d日", "d MMMM yyyy", "MMMM d", "EEEE, MMMM d"]
            .map { formattedDate(date, format: $0) }
        let predicates = labels.map { NSPredicate(format: "label CONTAINS %@", $0) }
        let fullDate = app.collectionViews.buttons
            .matching(NSCompoundPredicate(orPredicateWithSubpredicates: predicates)).firstMatch
        if fullDate.waitForExistence(timeout: 2) {
            fullDate.tap()
        } else {
            // Some OS versions expose a calendar day as a numbered cell.
            let day = formattedDate(date, format: "d")
            let cell = app.collectionViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", day)).firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 3), app.debugDescription)
            cell.tap()
        }
        // Compact pickers may remain open after selection; dismiss outside
        // the popover without navigating away from the summary.
        app.navigationBars["收支汇总"].tap()
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openSummary(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.buttons["账本"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["账本"].tap()
        openSummaryFromLedger(app)
    }

    @MainActor
    private func openSummaryFromLedger(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["ledgerSummary"].waitForExistence(timeout: 5))
        app.buttons["ledgerSummary"].tap()
        XCTAssertTrue(app.navigationBars["收支汇总"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func backToLedger(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertTotals(_ app: XCUIApplication, expense: String, income: String, net: String, count: Int) {
        assertValue(app, id: "summaryExpense", value: "SGD \(expense)")
        assertValue(app, id: "summaryIncome", value: "SGD \(income)")
        assertValue(app, id: "summaryNet", value: "SGD \(net)")
        assertValue(app, id: "summaryExpenseCount", value: "\(count) 笔")
    }

    @MainActor
    private func assertValue(_ app: XCUIApplication, id: String, value: String) {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<4 {
            if row.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, value, "\(id): \(row.debugDescription)")
    }

    @MainActor
    private func createTransaction(_ app: XCUIApplication, description: String, amount: String,
                                   rmb: Bool = false, income: Bool = false) {
        let manual = app.buttons["手动记账"]
        if !manual.isHittable { app.swipeUp() }
        manual.tap()
        if income { app.segmentedControls["manualType"].buttons["个人收入"].tap() }
        replace(app, field: app.textFields["manualAmount"], with: amount)
        replace(app, field: app.textFields["manualDescription"], with: description)
        dismissKeyboard(app)
        if rmb {
            let picker = app.buttons["manualAccount"]
            if !picker.isHittable { app.swipeUp() }
            picker.tap()
            app.buttons["人民币支付"].firstMatch.tap()
        }
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openRecord(_ app: XCUIApplication, description: String) {
        let row = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", description)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["完成"]
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func replace(_ app: XCUIApplication, field: XCUIElement, with text: String) {
        dismissKeyboard(app)
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        for _ in 0..<3 {
            if field.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(field.isHittable)
        let value = field.value as? String ?? ""
        let current = value == field.placeholderValue ? "" : value
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        if !current.isEmpty {
            field.press(forDuration: 1.0)
            let selectAll = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"]))
                .firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 3))
            selectAll.tap()
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    private func dateTitle(_ date: Date, month: Bool) -> String {
        formattedDate(date, format: month ? "yyyy年M月" : "yyyy年M月d日")
    }

    private func formattedDate(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")!
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
