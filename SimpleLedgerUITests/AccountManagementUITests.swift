import XCTest

final class AccountManagementUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testInvalidAccountInputAndCancelledAddDoNotPersist() {
        let app = launchIsolatedApp()
        openAccounts(app)
        XCTAssertTrue(app.staticTexts["暂无账户"].waitForExistence(timeout: 3))
        app.buttons["accountAdd"].tap()
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["好"].tap()

        replace(app.textFields["accountName"], with: "Invalid account")
        // 3.0: a third decimal can no longer be typed; a trailing point still
        // reaches the save check and is refused.
        replace(app.textFields["accountInitialBalance"], with: "1.")
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["好"].tap()
        XCTAssertEqual(app.textFields["accountName"].value as? String, "Invalid account")
        XCTAssertEqual(app.textFields["accountInitialBalance"].value as? String, "1.")
        app.buttons["accountCancel"].tap()
        XCTAssertTrue(app.staticTexts["暂无账户"].waitForExistence(timeout: 3))

        app.buttons["accountAdd"].tap()
        replace(app.textFields["accountName"], with: "Cancelled account")
        app.buttons["accountCancel"].tap()
        app.terminate()
        app.launch()
        openAccounts(app)
        XCTAssertTrue(app.staticTexts["暂无账户"].waitForExistence(timeout: 3))
        XCTAssertEqual(accountRows(app).count, 0)
    }

    @MainActor
    func testMultipleAccountsMetadataBalanceConfirmationAndRestart() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Bank A", balance: "100.25")
        addAccount(app, name: "Bank B", balance: "20.00")
        XCTAssertEqual(accountRows(app).count, 2)
        let original = accountRow(app, name: "Bank A")
        let identity = original.identifier
        XCTAssertTrue(original.label.contains("100.25"))
        original.tap()

        replace(app.textFields["accountName"], with: "Cancelled rename")
        app.buttons["accountCancel"].tap()
        XCTAssertTrue(accountRow(app, name: "Bank A").waitForExistence(timeout: 3))
        XCTAssertFalse(accountRow(app, name: "Cancelled rename").exists)

        accountRow(app, name: "Bank A").tap()
        replace(app.textFields["accountName"], with: "Daily funds")
        app.buttons["accountType-cash"].tap()
        let addAlias = app.buttons["accountAliasAdd"]
        if !addAlias.isHittable { app.swipeUp() }
        addAlias.tap()
        replace(app.descendants(matching: .any).matching(identifier: "accountAlias0").firstMatch, with: "Spending")
        dismissKeyboard(app)
        let balance = app.textFields["accountInitialBalance"]
        if !balance.isHittable { app.swipeDown() }
        replace(balance, with: "80.50")
        app.buttons["accountSave"].tap()
        let confirmation = app.alerts["更正初始余额？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["继续编辑"].tap()
        XCTAssertTrue(app.textFields["accountName"].exists)
        app.buttons["accountSave"].tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["确认更正"].firstMatch.tap()
        let renamed = accountRow(app, name: "Daily funds")
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        XCTAssertEqual(renamed.identifier, identity)
        XCTAssertEqual(accountRows(app).count, 2)
        XCTAssertTrue(renamed.label.contains("80.50"))
        XCTAssertTrue(renamed.label.contains("现金"))

        app.terminate()
        app.launch()
        openAccounts(app)
        XCTAssertEqual(accountRows(app).count, 2)
        XCTAssertEqual(accountRow(app, name: "Daily funds").identifier, identity)
        XCTAssertTrue(accountRow(app, name: "Bank B").label.contains("20.00"))
        accountRow(app, name: "Daily funds").tap()
        XCTAssertEqual(app.textFields["accountInitialBalance"].value as? String, "80.50")
        let alias = app.descendants(matching: .any).matching(identifier: "accountAlias0").firstMatch
        if !alias.isHittable { app.swipeUp() }
        XCTAssertEqual(alias.value as? String, "Spending")
        app.buttons["accountCancel"].tap()
    }

    @MainActor
    func testTransactionCanSelectSecondBankCancelAndClearAccount() {
        let app = launchIsolatedApp()
        openAccounts(app)
        // 3.0: balances may not go negative, so both banks hold some money.
        addAccount(app, name: "First bank", balance: "10.00")
        addAccount(app, name: "Second bank", balance: "10.00")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let manual = app.buttons["手动记账"]
        XCTAssertTrue(manual.waitForExistence(timeout: 3))
        if !manual.isHittable { app.swipeUp() }
        manual.tap()
        replace(app.textFields["manualAmount"], with: "5.80")
        replace(app.textFields["manualDescription"], with: "Account choice")
        dismissKeyboard(app)
        XCTAssertTrue(app.buttons["First bank · 银行卡"].waitForExistence(timeout: 3))
        app.chooseManualPayment("Second bank · 银行卡")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        app.openLedger()
        let row = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", "Account choice")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.openTransactionEditor(row)
        XCTAssertTrue(app.staticTexts["原来源账户：Second bank"].waitForExistence(timeout: 3))
        app.chooseManualPayment("First bank · 银行卡")
        LedgerUITestSupport.cancelEditor(in: app)
        app.openTransactionEditor(row)
        XCTAssertTrue(app.staticTexts["原来源账户：Second bank"].waitForExistence(timeout: 3))
        app.segmentedControls["manualType"].buttons["个人收入"].tap()
        app.buttons["manualSave"].tap()
        app.returnToLedger()
        app.openTransactionEditor(row)
        XCTAssertTrue(app.staticTexts["原目标账户：Second bank"].waitForExistence(timeout: 3))
        app.segmentedControls["manualType"].buttons["个人支出"].tap()
        app.buttons["manualSave"].tap()
        app.returnToLedger()
        app.openTransactionEditor(row)
        XCTAssertTrue(app.staticTexts["原来源账户：Second bank"].waitForExistence(timeout: 3))
        app.chooseManualPayment("未指定账户")
        app.buttons["manualSave"].tap()
        app.returnToLedger()

        app.terminate()
        app.launch()
        app.openLedger()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.openTransactionEditor(row)
        let unspecified = app.buttons["未指定账户"].firstMatch
        for _ in 0..<3 where !unspecified.isHittable { app.swipeUp() }
        XCTAssertTrue(unspecified.isSelected, "The unspecified chip is the saved choice.")
        XCTAssertFalse(app.staticTexts["原来源账户：Second bank"].exists)
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "5.80")
        app.navigationBars.buttons["取消"].tap()
    }

    @MainActor
    func testAliasRemovalAndSecondCurrencySurviveReopening() {
        let app = launchIsolatedApp()
        openAccounts(app)
        app.buttons["accountAdd"].tap()
        replace(app.textFields["accountName"], with: "Travel cash")
        dismissKeyboard(app)
        app.buttons["accountType-cash"].tap()
        XCTAssertFalse(app.buttons["accountPrimaryCurrency"].exists, "Cash has no primary currency (3.0).")
        let addCurrency = app.buttons["accountAddCurrency"]
        let yen = app.buttons["日元 JPY"]
        for _ in 0..<3 where !yen.exists {
            addCurrency.tap()
            _ = yen.waitForExistence(timeout: 3)
        }
        yen.tap()
        let yenBalance = app.textFields["accountInitialBalance-JPY"]
        XCTAssertTrue(yenBalance.waitForExistence(timeout: 3))
        // Let the menu finish closing before the field takes keyboard focus.
        for _ in 0..<3 where !app.keyboards.firstMatch.exists {
            yenBalance.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        }
        replace(yenBalance, with: "12000")
        dismissKeyboard(app)

        let addAlias = app.buttons["accountAliasAdd"]
        if !addAlias.isHittable { app.swipeUp() }
        addAlias.tap()
        let firstAlias = app.textFields["accountAlias0"]
        if !firstAlias.isHittable { app.swipeUp() }
        firstAlias.tap()
        firstAlias.typeText("First alias")
        XCTAssertEqual(firstAlias.value as? String, "First alias")
        dismissKeyboard(app)
        if !addAlias.isHittable { app.swipeUp() }
        addAlias.tap()
        let secondAlias = app.textFields["accountAlias1"]
        if !secondAlias.isHittable { app.swipeUp() }
        secondAlias.tap()
        secondAlias.typeText("Second alias")
        XCTAssertEqual(secondAlias.value as? String, "Second alias")
        dismissKeyboard(app)
        let removeFirst = app.buttons["移除别名 1"]
        if !removeFirst.isHittable { app.swipeUp() }
        removeFirst.tap()
        XCTAssertEqual(firstAlias.value as? String, "Second alias")
        XCTAssertFalse(secondAlias.exists)
        removeFirst.tap()
        XCTAssertFalse(firstAlias.exists)
        app.buttons["accountSave"].tap()
        let row = accountRow(app, name: "Travel cash")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("JPY 12,000.00"))
        XCTAssertTrue(app.descendants(matching: .any)["accountCurrentTotal-JPY"].exists)

        app.terminate()
        app.launch()
        openAccounts(app)
        accountRow(app, name: "Travel cash").tap()
        XCTAssertEqual(app.textFields["accountInitialBalance-JPY"].value as? String, "12000.00")
        XCTAssertFalse(firstAlias.exists)
        app.buttons["accountCancel"].tap()
    }

    @MainActor
    func testDeletingAnAccountAsksOnceAndRemovesItFromTheList() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Old card", balance: "50.00")
        accountRow(app, name: "Old card").tap()
        let delete = app.buttons["accountDelete"]
        for _ in 0..<3 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = app.buttons["accountConfirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["暂无账户"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openAccounts(app)
        XCTAssertTrue(app.staticTexts["暂无账户"].waitForExistence(timeout: 3))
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
        let button = app.navigationBars.buttons["账户"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.navigationBars["账户"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func addAccount(_ app: XCUIApplication, name: String, balance: String) {
        app.buttons["accountAdd"].tap()
        replace(app.textFields["accountName"], with: name)
        replace(app.textFields["accountInitialBalance"], with: balance)
        app.buttons["accountSave"].tap()
        XCTAssertTrue(accountRow(app, name: name).waitForExistence(timeout: 5))
    }

    @MainActor
    private func accountRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-"))
    }

    @MainActor
    private func accountRow(_ app: XCUIApplication, name: String) -> XCUIElement {
        accountRows(app).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["完成"]
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func replace(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let current = field.value as? String ?? ""
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        // The extra deletes are harmless at the beginning and avoid depending
        // on placeholder text being reported as a value for an empty field.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
        XCTAssertEqual(field.value as? String, text)
    }
}
