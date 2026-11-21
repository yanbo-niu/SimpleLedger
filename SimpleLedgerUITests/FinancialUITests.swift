import XCTest

/// All entry, edit and relaunch checks use a unique explicitly selected disk
/// store. The normal simulator ledger is never seeded, cleared or edited.
final class FinancialUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testBalancesFollowExpenseEditsReassignmentAndDeletion() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Bank A", balance: "100.00")
        addAccount(app, name: "Bank B", balance: "50.00")
        goHome(app)

        createTransaction(app, description: "Balance expense", amount: "5.80", payment: "Bank A · 银行卡")
        assertBalances(app, values: ["Bank A": "94.20", "Bank B": "50.00"])
        openRecord(app, description: "Balance expense")
        replace(app, field: app.textFields["manualAmount"], with: "8.50")
        saveEdit(app)
        assertBalances(app, values: ["Bank A": "91.50", "Bank B": "50.00"])

        openRecord(app, description: "Balance expense")
        choosePayment(app, "Bank B · 银行卡")
        saveEdit(app)
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "41.50"])
        // Re-entering the account list must recompute, never apply another debit.
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "41.50"])
        app.terminate()
        app.launch()
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "41.50"])

        openRecord(app, description: "Balance expense")
        let delete = app.buttons["deleteTransaction"]
        if !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = app.buttons.matching(identifier: "confirmDeleteTransaction").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertFalse(record(app, description: "Balance expense").exists)
        goHome(app)
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "50.00"])
        app.terminate()
        app.launch()
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "50.00"])
    }

    @MainActor
    func testUnspecifiedAndAccountSwitchingSurviveRelaunch() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Daily bank", balance: "100.00")
        goHome(app)
        // 3.0: new records no longer offer 人民币支付; an unspecified account
        // likewise counts the spending without moving any balance.
        createTransaction(app, description: "RMB lunch", amount: "8.00", payment: "未指定账户")
        assertBalances(app, values: ["Daily bank": "100.00"])
        XCTAssertFalse(app.buttons["人民币支付"].exists)
        app.terminate()
        app.launch()

        openRecord(app, description: "RMB lunch")
        let unspecifiedChip = app.buttons["未指定账户"].firstMatch
        for _ in 0..<3 where !unspecifiedChip.isHittable { app.swipeUp() }
        XCTAssertTrue(unspecifiedChip.isSelected)
        XCTAssertFalse(app.buttons["人民币支付"].exists)
        app.swipeDown()
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "8.00")
        choosePayment(app, "Daily bank · 银行卡")
        saveEdit(app)
        assertBalances(app, values: ["Daily bank": "92.00"])

        openRecord(app, description: "RMB lunch")
        choosePayment(app, "未指定账户")
        saveEdit(app)
        assertBalances(app, values: ["Daily bank": "100.00"])
        createTransaction(app, description: "Approved income", amount: "12.50",
                          payment: "Daily bank · 银行卡", isIncome: true)
        assertBalances(app, values: ["Daily bank": "112.50"])
        app.terminate()
        app.launch()
        assertBalances(app, values: ["Daily bank": "112.50"])
        app.openLedger()
        let expense = record(app, description: "RMB lunch")
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        XCTAssertTrue(expense.label.contains("SGD 8.00"))
        XCTAssertTrue(expense.label.contains("未指定账户"))
        XCTAssertTrue(record(app, description: "Approved income").label.contains("+SGD 12.50"))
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
    private func openAccounts(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.buttons["账户"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["账户"].tap()
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func account(_ app: XCUIApplication, name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-"))
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    @MainActor
    private func addAccount(_ app: XCUIApplication, name: String, balance: String) {
        app.buttons["accountAdd"].tap()
        replace(app, field: app.textFields["accountName"], with: name)
        replace(app, field: app.textFields["accountInitialBalance"], with: balance)
        app.buttons["accountSave"].tap()
        XCTAssertTrue(account(app, name: name).waitForExistence(timeout: 5))
    }

    @MainActor
    private func goHome(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertBalances(_ app: XCUIApplication, values: [String: String]) {
        openAccounts(app)
        for (name, amount) in values {
            let row = account(app, name: name)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue(row.label.contains("新币余额 SGD \(amount)"), row.label)
        }
        goHome(app)
    }

    @MainActor
    private func createTransaction(_ app: XCUIApplication, description: String, amount: String,
                                   payment: String, isIncome: Bool = false) {
        let manual = app.buttons["手动记账"]
        if !manual.isHittable { app.swipeUp() }
        manual.tap()
        if isIncome { app.segmentedControls["manualType"].buttons["个人收入"].tap() }
        replace(app, field: app.textFields["manualAmount"], with: amount)
        replace(app, field: app.textFields["manualDescription"], with: description)
        choosePayment(app, payment)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func choosePayment(_ app: XCUIApplication, _ label: String) {
        dismissKeyboard(app)
        app.chooseManualPayment(label)
    }

    @MainActor
    private func record(_ app: XCUIApplication, description: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", description)).firstMatch
    }

    @MainActor
    private func openRecord(_ app: XCUIApplication, description: String) {
        app.openLedger()
        let row = record(app, description: description)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.openTransactionEditor(row)
    }

    @MainActor
    private func saveEdit(_ app: XCUIApplication) {
        dismissKeyboard(app)
        app.buttons["manualSave"].tap()
        app.returnToLedger()
        goHome(app)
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
        // Empty fields expose their hint as value. Opening balance instead has
        // a real default 0.00, which happens to match its placeholder.
        let current = value == field.placeholderValue && field.identifier != "accountInitialBalance" ? "" : value
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        if !current.isEmpty && field.identifier == "manualAmount" {
            // The large centred amount: put the caret at the end and delete.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        } else if !current.isEmpty {
            // Native selection resolves the field after keyboard-driven scroll.
            // A second edge-coordinate tap can use its old frame and lose focus.
            field.press(forDuration: 1.0)
            let selectAll = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"]))
                .firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 3), "无法全选 \(field.identifier) 中的原值")
            selectAll.tap()
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }
}
