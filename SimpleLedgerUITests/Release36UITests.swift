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

    @MainActor
    func testCancelAsksOnlyWhenSomethingWasTyped() {
        let app = launch()
        app.buttons["手动记账"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForNonExistence(timeout: 3), "An untouched form closes at once.")

        app.buttons["手动记账"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        app.textFields["manualAmount"].tap()
        app.textFields["manualAmount"].typeText("9.30")
        app.navigationBars.buttons["取消"].tap()
        let alert = app.alerts["放弃已填的内容？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        shoot(app, "discard")
        alert.buttons["继续填写"].tap()
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "9.30")
        app.navigationBars.buttons["取消"].tap()
        alert.buttons["放弃"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testEditingAsksOnlyWhenSomethingChanged() {
        let app = launch()
        addExpense("奶茶", "5.20", in: app)
        app.navigationBars.buttons["账本"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "savedTransactionRow").firstMatch
        XCTAssertTrue(app.staticTexts["summaryPeriodTitle"].waitForExistence(timeout: 5))
        for _ in 0..<3 where !(row.exists && row.isHittable) { app.swipeUp() }
        app.openTransactionEditor(row)
        let amount = app.textFields["manualAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3), "Nothing changed, nothing to ask.")
        app.buttons["transactionDetailEdit"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        // A third decimal is refused, so change the text instead.
        app.textFields["manualDescription"].tap()
        app.textFields["manualDescription"].typeText("大杯")
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(app.alerts["放弃已填的内容？"].waitForExistence(timeout: 3))
        app.confirmDiscardIfAsked()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testBackupBringsBackTheRecordsAfterReopening() {
        let id = UUID().uuidString
        var app = launch(["-stage36-backup-test"], store: id)
        addExpense("奶茶", "5.20", in: app)
        openBackup(app)
        app.buttons["backupCreate"].tap()
        XCTAssertTrue(app.staticTexts["backupSaved"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        addExpense("备份后记的", "8.00", in: app)

        openBackup(app)
        app.buttons["backupChoose"].tap()
        let count = app.descendants(matching: .any)["backupTransactions"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertTrue(count.label.contains("1 条"), count.label)
        shoot(app, "backup page")
        let restore = app.buttons["backupRestore"]
        for _ in 0..<3 where !restore.isHittable { app.swipeUp() }
        restore.tap()
        app.alerts["用备份替换现在的记录？"].buttons["替换"].tap()
        XCTAssertTrue(app.buttons["restoreCloseApp"].waitForExistence(timeout: 5))
        shoot(app, "restore ready")
        app.buttons["restoreCloseApp"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        app = launch(["-stage36-backup-test"], store: id)
        let done = app.alerts["已恢复备份"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.buttons["好"].tap()
        app.navigationBars.buttons["账本"].tap()
        let total = app.descendants(matching: .any)["summaryExpense-SGD"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.value as? String, "SGD 5.20")

        // Only once: a later launch keeps what is recorded afterwards.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        addExpense("恢复后记的", "1.00", in: app)
        app.terminate()
        app = launch(["-stage36-backup-test"], store: id)
        XCTAssertTrue(app.navigationBars.buttons["账本"].waitForExistence(timeout: 5))
        XCTAssertFalse(done.exists)
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.value as? String, "SGD 6.20")
    }

    /// The real system save sheet, with the dated file name.
    @MainActor
    func testBackupOpensTheSystemSaveSheet() {
        let app = launch()
        addExpense("奶茶", "5.20", in: app)
        openBackup(app)
        app.buttons["backupCreate"].tap()
        let name = app.textFields.matching(NSPredicate(format: "value BEGINSWITH '简记备份_'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        shoot(app, "save sheet")
    }

    @MainActor
    private func openBackup(_ app: XCUIApplication) {
        app.navigationBars.buttons["设置"].tap()
        let link = app.buttons["settingsBackup"]
        for _ in 0..<4 where !(link.exists && link.isHittable) { app.swipeUp() }
        link.tap()
        XCTAssertTrue(app.buttons["backupCreate"].waitForExistence(timeout: 5))
    }
}
