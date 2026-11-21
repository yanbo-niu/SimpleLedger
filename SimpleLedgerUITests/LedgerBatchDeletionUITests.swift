import XCTest

/// Each test creates its own UUID disk store through the existing test-only
/// configuration. Relaunch checks reopen that store, never the user's ledger.
final class LedgerBatchDeletionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testSelectionDeselectionAndBothCancellationsPreserveTransactions() {
        let app = launchIsolatedApp()
        openLedger(app)
        XCTAssertFalse(app.buttons["ledgerSelect"].isEnabled)
        back(app, title: "简记")
        createExpense(app, description: "Stage27 同名交易", amount: "2.00")
        createExpense(app, description: "Stage27 同名交易", amount: "3.00")
        openLedger(app)
        beginSelection(app)
        XCTAssertFalse(app.buttons["ledgerDeleteSelected"].isEnabled)
        selectRow(app, description: "Stage27 同名交易", amount: "2.00")
        assertSelectionCount(app, 1)
        selectRow(app, description: "Stage27 同名交易", amount: "3.00")
        assertSelectionCount(app, 2)
        selectRow(app, description: "Stage27 同名交易", amount: "2.00")
        assertSelectionCount(app, 1)
        XCTAssertFalse(app.textFields["manualAmount"].exists)

        // 全选 / 取消全选 and manual-tick sync.
        let toggle = app.buttons["selectAllToggle"]
        let count = app.staticTexts["ledgerSelectionCount"]
        XCTAssertEqual(toggle.label, "全选")
        toggle.tap()
        XCTAssertEqual(count.label, "已选 2 / 共 2 笔可选")
        XCTAssertEqual(toggle.label, "取消全选")
        selectRow(app, description: "Stage27 同名交易", amount: "3.00")
        XCTAssertEqual(count.label, "已选 1 / 共 2 笔可选")
        XCTAssertEqual(toggle.label, "全选")
        selectRow(app, description: "Stage27 同名交易", amount: "3.00")
        XCTAssertEqual(toggle.label, "取消全选")
        toggle.tap()
        XCTAssertEqual(count.label, "已选 0 / 共 2 笔可选")
        selectRow(app, description: "Stage27 同名交易", amount: "2.00")
        app.buttons["ledgerCancelSelection"].tap()
        XCTAssertFalse(toggle.exists)
        XCTAssertFalse(app.staticTexts["ledgerSelectionCount"].exists)
        assertRows(app, descriptions: ["Stage27 同名交易"], count: 2)

        beginSelection(app)
        selectRow(app, description: "Stage27 同名交易", amount: "2.00")
        selectRow(app, description: "Stage27 同名交易", amount: "3.00")
        prepareDeletion(app, count: 2)
        capture(app, name: "Stage27 exact-count destructive confirmation")
        app.alerts.buttons["保留全部"].firstMatch.tap()
        XCTAssertFalse(app.buttons.matching(identifier: "ledgerConfirmDeletion").firstMatch.exists)
        assertSelectionCount(app, 2)
        assertRows(app, descriptions: ["Stage27 同名交易"], count: 2)
        XCTAssertTrue(app.buttons["ledgerDeleteSelected"].isEnabled)
        capture(app, name: "Stage27 cancellation preserves selected transactions")

        // Leaving the page also discards selection and the cancelled request.
        back(app, title: "简记")
        openLedger(app)
        XCTAssertFalse(app.staticTexts["ledgerSelectionCount"].exists)
        XCTAssertTrue(app.buttons["ledgerSelect"].exists)
        app.terminate()
        app.launch()
        openLedger(app)
        assertRows(app, descriptions: ["Stage27 同名交易"], count: 2)
        XCTAssertFalse(app.staticTexts["ledgerSelectionCount"].exists)
    }

    @MainActor
    func testOnlySelectedTransactionsDeleteAndBalancesSummaryRawEntrySurviveRelaunch() {
        let app = launchIsolatedApp()
        addBank(app, name: "Stage27 bank", balance: "100.00")
        let memo = "Stage27 保留原文"
        saveRawEntry(app, memo: memo)
        createExpense(app, description: "Stage27 删除银行消费", amount: "8.50", payment: "Stage27 bank · 银行卡")
        createExpense(app, description: "Stage27 删除人民币消费", amount: "2.00", payment: "未指定账户")
        createExpense(app, description: "Stage27 保留交易", amount: "3.25", payment: "Stage27 bank · 银行卡")
        assertBankBalance(app, name: "Stage27 bank", amount: "88.25")
        openLedger(app)
        openSummary(app)
        assertSummary(app, expense: "13.75", count: 3)
        back(app, title: "账本")

        beginSelection(app)
        selectRow(app, description: "Stage27 删除银行消费")
        selectRow(app, description: "Stage27 删除人民币消费")
        assertSelectionCount(app, 2)
        prepareDeletion(app, count: 2)
        app.buttons.matching(identifier: "ledgerConfirmDeletion").firstMatch.tap()
        let result = app.staticTexts["ledgerDeletionResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertEqual(result.label, "已删除 2 笔交易。原文、候选及其他交易均保留。")
        XCTAssertFalse(app.buttons["ledgerDeleteSelected"].exists)
        XCTAssertFalse(app.buttons.matching(identifier: "ledgerConfirmDeletion").firstMatch.exists)
        assertRows(app, descriptions: ["Stage27 保留交易"], count: 1)
        XCTAssertFalse(row(app, description: "Stage27 删除银行消费").exists)
        XCTAssertFalse(row(app, description: "Stage27 删除人民币消费").exists)
        capture(app, name: "Stage27 selective deletion keeps unrelated transaction")
        openSummary(app)
        assertSummary(app, expense: "3.25", count: 1)
        back(app, title: "账本")
        back(app, title: "简记")
        assertBankBalance(app, name: "Stage27 bank", amount: "96.75")
        assertRawEntry(app, memo: memo)

        app.terminate()
        app.launch()
        assertBankBalance(app, name: "Stage27 bank", amount: "96.75")
        assertRawEntry(app, memo: memo)
        openLedger(app)
        assertRows(app, descriptions: ["Stage27 保留交易"], count: 1)
        XCTAssertFalse(app.staticTexts["ledgerSelectionCount"].exists)
        XCTAssertFalse(app.staticTexts["ledgerDeletionResult"].exists)
        openSummary(app)
        assertSummary(app, expense: "3.25", count: 1)
    }

    @MainActor
    func testRestartBeforeDestructiveConfirmationPreservesLedgerAndDropsSelection() {
        let app = launchIsolatedApp()
        createExpense(app, description: "Stage27 未确认删除", amount: "5.80")
        openLedger(app)
        beginSelection(app)
        selectRow(app, description: "Stage27 未确认删除")
        prepareDeletion(app, count: 1)
        app.terminate()
        app.launch()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        openLedger(app)
        assertRows(app, descriptions: ["Stage27 未确认删除"], count: 1)
        XCTAssertFalse(app.staticTexts["ledgerSelectionCount"].exists)
        XCTAssertFalse(app.buttons["ledgerDeleteSelected"].exists)
        XCTAssertFalse(app.buttons.matching(identifier: "ledgerConfirmDeletion").firstMatch.exists)
        beginSelection(app)
        assertSelectionCount(app, 0)
        XCTAssertFalse(app.buttons["ledgerDeleteSelected"].isEnabled)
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
    private func openLedger(_ app: XCUIApplication) {
        let ledger = app.navigationBars.buttons["账本"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5))
        ledger.tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        app.scrollToLedgerTransactions()
    }

    @MainActor
    private func back(_ app: XCUIApplication, title: String) {
        // The CSV export is a sheet over the ledger: close it first.
        let close = app.buttons["csvClose"]
        if close.exists && close.isHittable {
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        // The summary is now part of the ledger page, so this may already be the target.
        if !(app.navigationBars[title].exists && !app.descendants(matching: .any)["transactionDetail"].exists) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        if title == "账本" { app.scrollToLedgerTransactions() }
    }

    @MainActor
    private func beginSelection(_ app: XCUIApplication) {
        let select = app.buttons["ledgerSelect"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        XCTAssertTrue(select.isEnabled)
        select.tap()
        assertSelectionCount(app, 0)
        XCTAssertFalse(app.buttons["ledgerCSVExport"].exists)
        XCTAssertFalse(app.staticTexts["summaryPeriodTitle"].exists, "Selection hides the summary card.")
    }

    @MainActor
    private func row(_ app: XCUIApplication, description: String, amount: String? = nil) -> XCUIElement {
        let matches = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", description))
        if let amount { return matches.matching(NSPredicate(format: "label CONTAINS %@", "SGD \(amount)")).firstMatch }
        return matches.firstMatch
    }

    @MainActor
    private func selectRow(_ app: XCUIApplication, description: String, amount: String? = nil) {
        let selected = row(app, description: description, amount: amount)
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        selected.tap()
    }

    @MainActor
    private func assertRows(_ app: XCUIApplication, descriptions: [String], count: Int) {
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        // 3.0: the taller summary card can push the rows below the fold.
        for _ in 0..<3 where !rows.firstMatch.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        // 3.0: the summary card reloads after selection ends; let the list settle.
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", count), object: rows)
        _ = XCTWaiter.wait(for: [settled], timeout: 5)
        for _ in 0..<3 where rows.count < count { app.swipeUp() }
        XCTAssertEqual(rows.count, count)
        for description in descriptions { XCTAssertTrue(row(app, description: description).exists) }
    }

    @MainActor
    private func assertSelectionCount(_ app: XCUIApplication, _ count: Int) {
        let label = app.staticTexts["ledgerSelectionCount"]
        XCTAssertTrue(label.waitForExistence(timeout: 3))
        XCTAssertTrue(label.label.hasPrefix("已选 \(count) / 共 "), label.label)
    }

    @MainActor
    private func prepareDeletion(_ app: XCUIApplication, count: Int) {
        app.buttons["ledgerDeleteSelected"].tap()
        XCTAssertTrue(app.alerts["删除所选交易？"].waitForExistence(timeout: 3))
        let confirmation = app.buttons.matching(identifier: "ledgerConfirmDeletion").firstMatch
        XCTAssertTrue(confirmation.exists)
        XCTAssertEqual(confirmation.label, "确认删除 \(count) 笔")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "此操作无法撤销")).firstMatch.exists)
    }

    @MainActor
    private func openSummary(_ app: XCUIApplication) {
        LedgerUITestSupport.openSummary(in: app)
    }

    @MainActor
    private func assertSummary(_ app: XCUIApplication, expense: String, count: Int) {
        // 3.0: the card shows the SGD total; counts are no longer on it.
        LedgerUITestSupport.assertSGDExpense(app, expense)
    }

    @MainActor
    private func addBank(_ app: XCUIApplication, name: String, balance: String) {
        app.navigationBars.buttons["账户"].tap()
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 5))
        app.buttons["accountAdd"].tap()
        replace(app, field: app.textFields["accountName"], with: name)
        replace(app, field: app.textFields["accountInitialBalance"], with: balance)
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 5))
        back(app, title: "简记")
    }

    @MainActor
    private func assertBankBalance(_ app: XCUIApplication, name: String, amount: String) {
        app.navigationBars.buttons["账户"].tap()
        let account = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-"))
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        XCTAssertTrue(account.label.contains("新币余额 SGD \(amount)"), account.label)
        back(app, title: "简记")
    }

    @MainActor
    private func saveRawEntry(_ app: XCUIApplication, memo: String) {
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        dismissKeyboard(app)
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertRawEntry(_ app: XCUIApplication, memo: String) {
        app.tapHomeHistory()
        let original = app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS %@", memo)).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(original.label.contains("未转录"))
        back(app, title: "简记")
    }

    @MainActor
    private func createExpense(_ app: XCUIApplication, description: String, amount: String,
                               payment: String? = nil) {
        let manual = app.buttons["手动记账"]
        reveal(manual, in: app)
        manual.tap()
        replace(app, field: app.textFields["manualAmount"], with: amount)
        replace(app, field: app.textFields["manualDescription"], with: description)
        dismissKeyboard(app)
        if let payment {
            app.chooseManualPayment(payment)
        }
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func replace(_ app: XCUIApplication, field: XCUIElement, with text: String) {
        dismissKeyboard(app)
        reveal(field, in: app)
        let value = field.value as? String ?? ""
        let current = value == field.placeholderValue && field.identifier != "accountInitialBalance" ? "" : value
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        if !current.isEmpty {
            field.press(forDuration: 1.0)
            let selectAll = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"])).firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 3))
            selectAll.tap()
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["完成"]
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            if element.exists, element.isHittable,
               element.frame.minY > app.navigationBars.firstMatch.frame.maxY,
               element.frame.maxY < app.frame.maxY - 20 { return }
            if element.exists && element.frame.minY < app.navigationBars.firstMatch.frame.maxY {
                app.swipeDown()
            } else { app.swipeUp() }
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
