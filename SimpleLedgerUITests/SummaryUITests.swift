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

        app.segmentedControls["summaryPeriod"].buttons["每月"].tap()
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, dateTitle(.now, month: true))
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
        screenshot.name = "Stage 18 empty daily summary"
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
        for _ in 0..<3 {
            if app.segmentedControls["summaryPeriod"].isHittable { break }
            app.swipeDown()
        }
        app.segmentedControls["summaryPeriod"].buttons["每月"].tap()
        assertTotals(app, expense: "10.00", income: "20.00", net: "10.00", count: 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage 18 monthly summary and categories"
        screenshot.lifetime = .keepAlways
        add(screenshot)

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
        app.segmentedControls["summaryPeriod"].buttons["每月"].tap()
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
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
        if id.contains("Category") {
            for _ in 0..<3 {
                if row.exists { break }
                app.swipeUp()
            }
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
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")!
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = month ? "yyyy年M月" : "yyyy年M月d日"
        return formatter.string(from: date)
    }
}
