import XCTest

/// 2.1: the home "昨天" row opens the ledger on 昨天; every other entry opens on 今天.
/// Uses the isolated Stage 28 "complete" fixture: two approved meal expenses
/// yesterday (SGD 5.80 RMB + SGD 2.00 unspecified). No production data is touched.
final class LedgerRangeUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testHomeYesterdayRowOpensYesterdayAndToolbarOpensToday() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage28-notification-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE28_NOTIFICATION_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE28_REPORT_FIXTURE"] = "complete"
        app.launch()

        let row = app.descendants(matching: .any)["homeYesterdayRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("昨天 2 笔支出"), row.label)
        XCTAssertTrue(row.label.contains("SGD 7.80"), row.label)
        row.tap()

        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        let period = app.segmentedControls["summaryPeriod"]
        XCTAssertTrue(period.buttons["昨天"].isSelected)
        assertSegmentsFit(period)
        XCTAssertEqual(app.staticTexts["summaryPeriodTitle"].label, "昨天 个人支出")
        // Same numbers as the home row.
        assertValue(app, id: "summaryExpense", value: "SGD 7.80")
        assertValue(app, id: "summaryExpenseCount", value: "2 笔")
        assertValue(app, id: "summaryExpenseCategory-meal", value: "SGD 7.80")
        XCTAssertEqual(categoryRows(app).count, 1)
        XCTAssertTrue(app.descendants(matching: .any)["summaryIncomeCategoryEmpty"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["summaryExpenseCategoryEmpty"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "2.1 yesterday ledger from home row"
        shot.lifetime = .keepAlways
        add(shot)
        app.scrollToLedgerTransactions()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "savedTransactionRow").count, 2)

        // Back home, the ordinary toolbar entry opens on 今天 (not the last choice).
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["summaryPeriod"].buttons["今天"].isSelected)
        assertValue(app, id: "summaryExpense", value: "SGD 0.00")
        XCTAssertTrue(app.descendants(matching: .any)["summaryExpenseCategoryEmpty"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["summaryIncomeCategoryEmpty"].exists)
        XCTAssertEqual(categoryRows(app).count, 0)

        // Switching to 昨天 in place shows the same totals as the home row.
        app.segmentedControls["summaryPeriod"].buttons["昨天"].tap()
        assertValue(app, id: "summaryExpense", value: "SGD 7.80")
        assertValue(app, id: "summaryExpenseCount", value: "2 笔")
        // Selection mode works on 昨天 like on 今天.
        XCTAssertTrue(app.buttons["ledgerSelect"].isEnabled)
    }

    @MainActor
    private func assertSegmentsFit(_ control: XCUIElement) {
        let titles = ["昨天", "今天", "本月", "今年", "自定义"]
        XCTAssertEqual(control.buttons.count, titles.count)
        for title in titles {
            let button = control.buttons[title]
            XCTAssertTrue(button.exists, title)
            XCTAssertTrue(button.isHittable, title)
        }
    }

    @MainActor
    private func categoryRows(_ app: XCUIApplication) -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format:
            "(identifier BEGINSWITH 'summaryExpenseCategory-' OR identifier BEGINSWITH 'summaryIncomeCategory-')"))
            .allElementsBoundByIndex.filter(\.exists)
    }

    @MainActor
    private func assertValue(_ app: XCUIApplication, id: String, value: String) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), id)
        XCTAssertEqual(element.value as? String, value, id)
    }
}
