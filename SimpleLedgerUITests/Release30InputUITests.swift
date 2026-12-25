import XCTest

/// 3.0 adjustment (2026-11-22): cash accounts may leave the name empty; every
/// amount field opens the decimal pad and drops anything but digits and one
/// point with at most two decimals.
final class Release30InputUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCashNameIsOptionalBankNameIsRequiredAndAmountFieldsFilterInput() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        app.navigationBars.buttons["账户"].tap()

        // Bank card: the name is still required.
        app.buttons["accountAdd"].tap()
        let name = app.textFields["accountName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertEqual(name.placeholderValue, "账户名称（必填）")
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.alerts["无法保存账户"].waitForExistence(timeout: 3))
        app.alerts.buttons["好"].tap()
        app.buttons["accountCancel"].tap()

        // Cash left empty twice: "现金", then "现金 2". The opening balance filters input.
        addCash(app, typedBalance: "12a.345", expected: "12.34")
        addCash(app, typedBalance: nil, expected: nil)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 5))
        let labels = (0..<rows.count).map { rows.element(boundBy: $0).label }
        XCTAssertTrue(labels.contains { $0.contains("现金 2") }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.hasPrefix("现金") && $0.contains("SGD 12.34") }, "\(labels)")

        // A named cash account keeps its name.
        app.buttons["accountAdd"].tap()
        app.buttons["accountType-cash"].tap()
        type(app, into: name, "Wallet")
        dismissKeyboard(app)
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Wallet")).firstMatch
            .waitForExistence(timeout: 5))

        // Balance adjustment.
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountLine-")).firstMatch
        line.swipeLeft()
        let adjust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountAdjust-")).firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 3))
        adjust.tap()
        checkAmount(app, app.textFields["adjustActualBalance"], typing: "7,5x9.1", expected: "7.59")
        app.buttons["adjustCancel"].tap()

        // The accounts page keeps only "+"; 兑换／转账 moved to the entry page.
        XCTAssertFalse(app.buttons["accountTransfer"].exists)

        // Manual entry amount.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let manual = app.buttons["手动记账"]
        XCTAssertTrue(manual.waitForExistence(timeout: 3))
        manual.tap()
        checkAmount(app, app.textFields["manualAmount"], typing: "8-.123", expected: "8.12")
        dismissKeyboard(app)

        // Exchange/transfer (third type on the entry page): both ends.
        app.segmentedControls["manualType"].buttons["兑换／转账"].tap()
        let from = app.textFields["transferFromAmount"]
        XCTAssertTrue(from.waitForExistence(timeout: 3))
        checkAmount(app, from, typing: "20.5.5", expected: "20.55")
        // Same currency: "to" still follows "from" after a dropped character.
        XCTAssertEqual(app.textFields["transferToAmount"].value as? String, "20.55")
        checkAmount(app, app.textFields["transferToAmount"], typing: "b3.999", expected: "3.99",
                    replacing: true) // it has followed "from" until now
    }

    /// On a small screen the keyboard's floating 完成 covered the opening balance.
    @MainActor
    func testKeyboardDoneDoesNotCoverOpeningBalance() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        app.navigationBars.buttons["账户"].tap()
        app.buttons["accountAdd"].tap()
        for type in ["cash", "bank", "transportCard", "other"] {
            let chip = app.buttons["accountType-\(type)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 3), type)
            chip.tap()
            checkNotCovered(app, app.textFields["accountInitialBalance"], type)
        }
        // The last of several currency lines, lower on the page.
        app.buttons["accountType-cash"].tap()
        for currency in ["日元 JPY", "人民币 CNY"] {
            app.buttons["accountAddCurrency"].tap()
            app.buttons[currency].tap()
        }
        checkNotCovered(app, app.textFields["accountInitialBalance-CNY"], "cash-third-line")
    }

    @MainActor
    private func checkNotCovered(_ app: XCUIApplication, _ field: XCUIElement, _ name: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3), name)
        field.tap()
        let done = app.toolbars.buttons["完成"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3), name)
        let clear = expectation(for: NSPredicate { _, _ in field.frame.maxY <= done.frame.minY }, evaluatedWith: nil)
        let result = XCTWaiter().wait(for: [clear], timeout: 4)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "opening-balance-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertEqual(result, .completed, "\(name): amount \(field.frame), 完成 \(done.frame)")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    }

    @MainActor
    private func addCash(_ app: XCUIApplication, typedBalance: String?, expected: String?) {
        app.buttons["accountAdd"].tap()
        let name = app.textFields["accountName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        app.buttons["accountType-cash"].tap()
        XCTAssertEqual(name.placeholderValue, "现金")
        if let typedBalance, let expected {
            checkAmount(app, app.textFields["accountInitialBalance"], typing: typedBalance, expected: expected,
                        replacing: true)
            dismissKeyboard(app)
        }
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.buttons["accountAdd"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// The field opens the decimal pad (digits and a point, no letters) and
    /// keeps only digits, one point and two decimals of what was typed.
    @MainActor
    private func checkAmount(_ app: XCUIApplication, _ field: XCUIElement, typing text: String, expected: String,
                             replacing: Bool = false) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.keys["1"].exists)
        XCTAssertFalse(app.keyboards.keys["a"].exists || app.keyboards.keys["A"].exists)
        if replacing, let current = field.value as? String, !current.isEmpty {
            // Put the caret after the existing "0.00" (as AccountManagementUITests.replace).
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        // One key at a time, as a person types (a burst can outrun the redraw).
        for character in text { field.typeText(String(character)) }
        XCTAssertEqual(field.value as? String, expected)
        XCTAssertTrue(app.toolbars.buttons["完成"].firstMatch.exists, "The keyboard toolbar offers 完成.")
        dismissKeyboard(app)
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1))
    }

    @MainActor
    private func type(_ app: XCUIApplication, into field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText(text)
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.toolbars.buttons["完成"].firstMatch
        if done.exists { done.tap() }
    }
}
