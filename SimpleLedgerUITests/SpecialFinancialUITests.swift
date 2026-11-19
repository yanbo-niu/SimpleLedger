import XCTest

/// Stage 16 flows use a separate store per test, retained only for that test's
/// relaunch checks. No fixture or deletion touches the normal simulator ledger.
final class SpecialFinancialUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testNonPersonalPaymentsReceiptsAndAccountAdjustmentSurviveRelaunch() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Bank A", balance: "100.00")
        goHome(app)

        beginSpecial(app, description: "Pay for friend")
        setMovement(app, index: 0, account: "Bank A", amount: "12.00")
        dismissKeyboard(app)
        let outgoing = app.switches.matching(identifier: "movementNegative0").firstMatch
        reveal(app, element: outgoing)
        XCTAssertEqual(outgoing.value as? String, "0")
        flip(outgoing)
        XCTAssertEqual(app.textFields["movementAmount0"].value as? String, "-12.00")
        saveNew(app)
        assertBalances(app, values: ["Bank A": "88.00"])

        beginSpecial(app, description: "Receive SGD give RMB")
        setMovement(app, index: 0, account: "Bank A", amount: "100.00")
        saveNew(app)
        assertBalances(app, values: ["Bank A": "188.00"])

        openAccounts(app)
        let adjustmentHelp = app.staticTexts["accountFooterHelp"]
        XCTAssertTrue(adjustmentHelp.exists && adjustmentHelp.label.contains("左滑某个币种可记录余额调整"))
        // 3.0: the adjustment is on the account's SGD line (same ID as the account here).
        let lineID = account(app, name: "Bank A").identifier.replacingOccurrences(of: "accountRow-", with: "")
        app.descendants(matching: .any)["accountLine-\(lineID)"].swipeLeft()
        let adjust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountAdjust-")).firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 3))
        adjust.tap()
        // The user enters the counted balance; the app records the difference for Bank A.
        XCTAssertTrue(app.buttons["adjustSave"].waitForExistence(timeout: 3))
        let current = app.descendants(matching: .any)["adjustCurrentBalance"]
        XCTAssertTrue(current.label.contains("188.00") || (current.value as? String)?.contains("188.00") == true)
        XCTAssertFalse(app.buttons["adjustSave"].isEnabled)
        replace(app, field: app.textFields["adjustActualBalance"], with: "188.00")
        dismissKeyboard(app)
        XCTAssertFalse(app.buttons["adjustSave"].isEnabled, "No change needs no adjustment.")
        replace(app, field: app.textFields["adjustActualBalance"], with: "193.00")
        dismissKeyboard(app)
        let difference = app.descendants(matching: .any)["adjustDifference"]
        XCTAssertTrue(difference.label.contains("+5.00") || (difference.value as? String)?.contains("+5.00") == true)
        app.buttons["adjustSave"].tap()
        XCTAssertTrue(app.navigationBars["账户"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["accountSyncChange-SGD"].exists)
        XCTAssertTrue(account(app, name: "Bank A").label.contains("新币余额 SGD 193.00"))
        goHome(app)

        app.terminate()
        app.launch()
        assertBalances(app, values: ["Bank A": "193.00"])
        app.openLedger()
        for name in ["Pay for friend", "Receive SGD give RMB", "Bank A余额调整"] {
            let saved = record(app, description: name)
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            XCTAssertTrue(saved.label.contains("0.00"), saved.label)
            XCTAssertFalse(saved.label.contains("−0.00"), saved.label)
            XCTAssertFalse(saved.label.contains("+0.00"), saved.label)
            XCTAssertFalse(saved.label.contains("正餐"), saved.label)
        }
    }

    @MainActor
    func testTransferPageKeepsFeeAndEditsAndDeletionRestoreBothAccounts() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Bank A", balance: "100.00")
        addAccount(app, name: "Bank B", balance: "20.00")

        // 3.0: transfers between the user's own accounts use the 兑换／转账 page.
        app.buttons["accountTransfer"].tap()
        XCTAssertTrue(app.buttons["transferSave"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["transferSave"].isEnabled, "Both ends empty cannot be saved.")
        chooseMenu(app, "transferFromAccount", "Bank A")
        chooseMenu(app, "transferToAccount", "Bank B")
        replace(app, field: app.textFields["transferFromAmount"], with: "50")
        XCTAssertEqual(app.textFields["transferToAmount"].value as? String, "50")
        replace(app, field: app.textFields["transferToAmount"], with: "49.50")
        dismissKeyboard(app)
        app.buttons["transferSave"].tap()
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 5))
        goHome(app)
        assertBalances(app, values: ["Bank A": "50.00", "Bank B": "69.50"])

        openTransfer(app, description: "Bank A → Bank B")
        replace(app, field: app.textFields["transferFromAmount"], with: "20")
        replace(app, field: app.textFields["transferToAmount"], with: "20")
        dismissKeyboard(app)
        app.buttons["transferSave"].tap()
        app.returnToLedger()
        goHome(app)
        assertBalances(app, values: ["Bank A": "80.00", "Bank B": "40.00"])
        app.terminate()
        app.launch()
        assertBalances(app, values: ["Bank A": "80.00", "Bank B": "40.00"])

        openTransfer(app, description: "Bank A → Bank B")
        let delete = app.buttons["transferDelete"]
        reveal(app, element: delete)
        delete.tap()
        let confirm = app.buttons.matching(identifier: "transferConfirmDelete").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        app.returnToLedger()
        XCTAssertFalse(record(app, description: "Bank A → Bank B").exists)
        goHome(app)
        assertBalances(app, values: ["Bank A": "100.00", "Bank B": "20.00"])
    }

    /// Ledger row → detail → 编辑 opens the 兑换／转账 sheet for a transfer.
    @MainActor
    private func openTransfer(_ app: XCUIApplication, description: String) {
        app.openLedger()
        let row = record(app, description: description)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let edit = app.buttons["transactionDetailEdit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.buttons["transferSave"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func chooseMenu(_ app: XCUIApplication, _ id: String, _ item: String) {
        let menu = app.buttons[id]
        let option = app.buttons[item].firstMatch
        for _ in 0..<3 where !option.exists {
            menu.tap()
            _ = option.waitForExistence(timeout: 3)
        }
        option.tap()
    }

    @MainActor
    func testIndependentPersonalAmountKeepsOverrideUntilPaymentMethodChanges() {
        let app = launchIsolatedApp()
        openAccounts(app)
        addAccount(app, name: "Bank A", balance: "100.00")
        goHome(app)

        openManual(app)
        replace(app, field: app.textFields["manualAmount"], with: "10.00")
        replace(app, field: app.textFields["manualDescription"], with: "Shared lunch")
        app.chooseManualPayment("Bank A · 银行卡")
        let independent = app.switches.matching(identifier: "customMovements").firstMatch
        reveal(app, element: independent)
        flip(independent)
        replace(app, field: app.textFields["movementAmount0"], with: "-20.00")
        saveNew(app)
        assertBalances(app, values: ["Bank A": "80.00"])

        openRecord(app, description: "Shared lunch")
        replace(app, field: app.textFields["manualAmount"], with: "15.00")
        saveEdit(app)
        assertBalances(app, values: ["Bank A": "80.00"])
        openRecord(app, description: "Shared lunch")
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "15.00")
        let delta = app.textFields["movementAmount0"]
        reveal(app, element: delta)
        XCTAssertEqual(delta.value as? String, "-20.00")
        // 3.0: 人民币支付 is no longer offered; an unspecified account also moves no balance.
        app.chooseManualPayment("未指定账户")
        saveEdit(app)
        assertBalances(app, values: ["Bank A": "100.00"])

        openRecord(app, description: "Shared lunch")
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "15.00")
        app.chooseManualPayment("Bank A · 银行卡")
        saveEdit(app)
        assertBalances(app, values: ["Bank A": "85.00"])
        app.terminate()
        app.launch()
        assertBalances(app, values: ["Bank A": "85.00"])
        app.openLedger()
        let saved = record(app, description: "Shared lunch")
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.label.contains("−15.00"), saved.label)
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG", "-stage14-account-test"]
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
    private func openManual(_ app: XCUIApplication) {
        let manual = app.buttons["手动记账"]
        reveal(app, element: manual)
        manual.tap()
        XCTAssertTrue(app.buttons["manualSave"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func beginSpecial(_ app: XCUIApplication, description: String, purpose: String = "非个人收付") {
        openManual(app)
        app.segmentedControls["manualType"].buttons["资金往来"].tap()
        if purpose != "非个人收付" { choose(app, picker: "manualPurpose", option: purpose) }
        replace(app, field: app.textFields["manualDescription"], with: description)
    }

    @MainActor
    private func setMovement(_ app: XCUIApplication, index: Int, account: String, amount: String) {
        choose(app, picker: "movementAccount\(index)", option: "\(account) · 银行卡")
        replace(app, field: app.textFields["movementAmount\(index)"], with: amount)
    }

    @MainActor
    private func choose(_ app: XCUIApplication, picker id: String, option label: String, scrollUpFirst: Bool = false) {
        dismissKeyboard(app)
        let picker = app.buttons.matching(identifier: id).firstMatch
        if scrollUpFirst && !picker.isHittable { app.swipeDown() }
        reveal(app, element: picker)
        picker.tap()
        let option = app.buttons[label].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        option.tap()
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
    private func saveNew(_ app: XCUIApplication) {
        dismissKeyboard(app)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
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

    /// Taps the switch control itself and retries once if the value did not change.
    @MainActor
    private func flip(_ element: XCUIElement) {
        let control = element.switches.firstMatch.exists ? element.switches.firstMatch : element
        let before = control.value as? String
        control.tap()
        // Turning a toggle on can insert rows above it and move it off screen;
        // only retry when it is still visible with an unchanged value.
        sleepBriefly()
        if control.exists, (control.value as? String) == before { control.tap() }
    }

    @MainActor
    private func reveal(_ app: XCUIApplication, element: XCUIElement) {
        for _ in 0..<3 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable, "无法显示 \(element.identifier)")
    }

    @MainActor
    private func replace(_ app: XCUIApplication, field: XCUIElement, with text: String) {
        // A decimal field may scroll when its keyboard appears. Do not issue a
        // second edge tap: its hit area can include the row's label, and the
        // resulting caret position is not a reliable way to clear signed text.
        dismissKeyboard(app)
        reveal(app, element: field)
        let value = field.value as? String ?? ""
        // This field contains a real default "0.00", identical to its hint.
        // Other new fields expose their hint as the accessibility value while
        // empty; populated fields must be selected in full before replacement.
        let containsOpeningBalance = field.identifier == "accountInitialBalance"
        let current = value == field.placeholderValue && !containsOpeningBalance ? "" : value
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        if !current.isEmpty && field.identifier == "manualAmount" {
            // The large centred amount: put the caret at the end and delete.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        } else if !current.isEmpty {
            // The element interaction resolves keyboard-driven scrolling before
            // using coordinates; a coordinate created immediately after tap can
            // retain the pre-keyboard frame and hit the keyboard's Done button.
            field.press(forDuration: 1.0)
            let selectAll = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"]))
                .firstMatch
            var canSelectAll = selectAll.waitForExistence(timeout: 1)
            if !canSelectAll && field.identifier.hasPrefix("movementAmount") {
                // Movement fields include their label and empty center in the
                // AX frame. Once scrolling resolves, press the numeric text.
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
                    .press(forDuration: 1.0)
                canSelectAll = selectAll.waitForExistence(timeout: 3)
            }
            if !canSelectAll {
                let screen = XCTAttachment(screenshot: app.screenshot())
                screen.name = "Text replacement menu - \(field.identifier)"
                screen.lifetime = .keepAlways
                add(screen)
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Text replacement hierarchy - \(field.identifier)"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
            }
            XCTAssertTrue(canSelectAll, "无法全选 \(field.identifier) 中的原值")
            selectAll.tap()
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }
}
