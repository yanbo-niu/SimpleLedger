import XCTest

/// Each test owns a UUID-selected disk store. No production ledger is read,
/// seeded or cleared; relaunches reuse only this test's store.
final class SummaryUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testEmptyRangesShowExplicitPeriodsZeroesAndNoEmptyCategories() {
        let app = launchIsolatedApp()
        openSummary(app)
        // The ledger opens on today; 昨天 is the first of five segments.
        XCTAssertTrue(app.segmentedControls["summaryPeriod"].buttons["今天"].isSelected)
        XCTAssertEqual(app.segmentedControls["summaryPeriod"].buttons.count, 5)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, "今天 个人支出")

        selectPeriod("昨天", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, "昨天 个人支出")
        selectPeriod("本月", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, formattedDate(.now, format: "M月") + " 个人支出")
        selectPeriod("今年", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, formattedDate(.now, format: "yyyy年") + " 个人支出")
        selectPeriod("自定义", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertTrue(app.datePickers["summaryStartDate"].exists)
        XCTAssertTrue(app.datePickers["summaryEndDate"].exists)

        // With no records, no category row is listed; each block shows one short line.
        selectPeriod("本月", in: app)
        let categoryRows = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'summaryExpenseCategory-' OR identifier BEGINSWITH 'summaryIncomeCategory-'"))
        XCTAssertEqual(categoryRows.count, 0)
        XCTAssertTrue(app.staticTexts["暂无支出"].exists)
        // 3.0: the 外币往来 row above the categories can push this below the fold.
        for _ in 0..<3 where !app.staticTexts["暂无收入"].exists { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["暂无收入"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Ledger empty month summary"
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
        let listed = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'summaryExpenseCategory-' OR identifier BEGINSWITH 'summaryIncomeCategory-'"))
        XCTAssertEqual(Set(listed.allElementsBoundByIndex.map(\.identifier)),
                       ["summaryExpenseCategory-meal", "summaryIncomeCategory-familyTransfer"])
        selectPeriod("昨天", in: app)
        assertTotals(app, expense: "0.00", income: "0.00", net: "0.00", count: 0)
        XCTAssertTrue(app.staticTexts["暂无支出"].exists)
        XCTAssertTrue(app.staticTexts["暂无收入"].exists)
        selectPeriod("本月", in: app)
        assertTotals(app, expense: "10.00", income: "20.00", net: "10.00", count: 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage 19 monthly summary and counts"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        for period in ["今天", "今年", "自定义"] {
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

        openRecord(app, description: "Summary RMB meal")
        replace(app, field: app.textFields["manualAmount"], with: "9.00")
        dismissKeyboard(app)
        app.buttons["manualSave"].tap()
        app.returnToLedger()
        openSummaryFromLedger(app)
        assertTotals(app, expense: "11.00", income: "20.00", net: "9.00", count: 2)
        assertValue(app, id: "summaryExpenseCategory-meal", value: "SGD 11.00")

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
        app.returnToLedger()
        openSummaryFromLedger(app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)

        app.terminate()
        app.launch()
        openSummary(app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
        selectPeriod("本月", in: app)
        assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
        for period in ["今天", "今年", "自定义"] {
            selectPeriod(period, in: app)
            assertTotals(app, expense: "2.00", income: "20.00", net: "18.00", count: 1)
            assertValue(app, id: "summaryIncomeCount", value: "1 笔")
            assertValue(app, id: "summaryPersonalCount", value: "2 笔")
        }
    }

    @MainActor
    func testCategoryRowOpensDetailThatRefreshesAndReturnsWhenEmpty() {
        let app = launchIsolatedApp()
        createTransaction(app, description: "Category meal A", amount: "3.00")
        createTransaction(app, description: "Category meal B", amount: "4.50")
        createTransaction(app, description: "Category income", amount: "20.00", income: true)
        openSummary(app)
        let row = app.descendants(matching: .any)["summaryExpenseCategory-meal"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()

        let title = app.descendants(matching: .any)["categoryDetailTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "正餐")
        assertValue(app, id: "categoryDetailTotal", value: "SGD 7.50")
        XCTAssertTrue(app.staticTexts["categoryDetailCount"].label.hasPrefix("2 笔"))
        let rows = app.descendants(matching: .any).matching(identifier: "categoryTransactionRow")
        XCTAssertEqual(rows.count, 2)
        XCTAssertFalse(rows.matching(NSPredicate(format: "label CONTAINS %@", "Category income")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "2.3 category detail"
        shot.lifetime = .keepAlways
        add(shot)

        // Deleting one refreshes the total; deleting the last returns to the ledger.
        for (remaining, total) in [(1, "SGD 3.00"), (0, "")] {
            rows.matching(NSPredicate(format: "label CONTAINS %@", remaining == 1 ? "Category meal B" : "Category meal A"))
                .firstMatch.tap()
            let delete = app.buttons["transactionDetailDelete"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            for _ in 0..<3 where !delete.isHittable { app.swipeUp() }
            delete.tap()
            let confirm = app.buttons.matching(identifier: "transactionDetailConfirmDelete").firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 3))
            confirm.tap()
            if remaining == 1 {
                if !title.waitForExistence(timeout: 3) { app.navigationBars.buttons.element(boundBy: 0).tap() }
                XCTAssertTrue(title.waitForExistence(timeout: 5))
                assertValue(app, id: "categoryDetailTotal", value: total)
                XCTAssertEqual(rows.count, 1)
            }
        }
        if !app.navigationBars["账本"].waitForExistence(timeout: 3) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
        XCTAssertTrue(app.staticTexts["暂无支出"].waitForExistence(timeout: 5))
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
        // The custom range opens on the 1st of this month through today; move
        // the start to today so choosing an earlier end date reverses the range.
        if hasEarlierDay { chooseDate(today, pickerID: "summaryStartDate", in: app) }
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
        if !button.isSelected { sleepBriefly(); button.tap() }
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
        app.navigationBars["账本"].tap()
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openSummary(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.buttons["账本"].waitForExistence(timeout: 5))
        app.openLedger()
        openSummaryFromLedger(app)
    }

    @MainActor
    private func openSummaryFromLedger(_ app: XCUIApplication) {
        LedgerUITestSupport.openSummary(in: app)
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
        // 2.10: negative amounts read "-SGD 5.80".
        assertValue(app, id: "summaryNet", value: net.hasPrefix("-") ? "-SGD \(net.dropFirst())" : "SGD \(net)")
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
            app.chooseManualPayment("未指定账户") // 3.0: 人民币支付 is not offered for new records
        }
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openRecord(_ app: XCUIApplication, description: String) {
        // Rows below the fold are not in the tree until scrolled into view.
        app.scrollToLedgerTransactions()
        let row = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", description)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.openTransactionEditor(row)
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
            // The 2.0 amount field is wide and centered: a press on its empty
            // middle shows no edit menu. Put the caret after the text by tapping
            // the trailing edge, then delete the old value.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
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
