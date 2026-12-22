import XCTest

/// 3.6：账本搜索、取消前先问一句、备份和恢复。
final class Release36UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ extra: [String] = [], store: String = UUID().uuidString) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"] + extra
        app.launchEnvironment["STAGE14_STORE_ID"] = store
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func addExpense(_ content: String, _ amount: String, in app: XCUIApplication) {
        app.buttons["手动记账"].tap()
        let amountField = app.textFields["manualAmount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        amountField.tap()
        amountField.typeText(amount)
        app.textFields["manualDescription"].tap()
        app.textFields["manualDescription"].typeText(content)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSearchFindsRecordsAndClearingItBringsTheLedgerBack() {
        let app = launch()
        addExpense("麻辣香锅", "9.30", in: app)
        addExpense("奶茶", "5.20", in: app)
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.staticTexts["summaryPeriodTitle"].waitForExistence(timeout: 5))
        shoot(app, "ledger")
        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("9.3")
        XCTAssertEqual(app.staticTexts["ledgerSearchCount"].label, "找到 1 笔")
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("麻辣香锅"))
        XCTAssertFalse(app.staticTexts["summaryPeriodTitle"].exists)
        shoot(app, "search")
        search.typeText("999")
        XCTAssertTrue(app.staticTexts["ledgerSearchEmpty"].waitForExistence(timeout: 3))
        for _ in 0..<6 { search.typeText(XCUIKeyboardKey.delete.rawValue) }
        XCTAssertTrue(app.staticTexts["summaryPeriodTitle"].waitForExistence(timeout: 3))
    }
}
