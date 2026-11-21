import XCTest

/// 3.0 stage 3: a foreign card spend waits (待补充), the user fills the
/// actual charge from 外币往来, and it moves to 最近补充.
final class Release30PendingUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testForeignCardSpendWaitsThenTheChargeIsFilledFromForeignActivity() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        app.navigationBars.buttons["账户"].tap()
        app.buttons["accountAdd"].tap()
        type(app, into: app.textFields["accountName"], "OCBC")
        // Same order as the account tests: move straight on with the keyboard up.
        replace(app, app.textFields["accountInitialBalance"], with: "100")
        dismissKeyboard(app)
        app.buttons["accountSave"].tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let manual = app.buttons["手动记账"]
        XCTAssertTrue(manual.waitForExistence(timeout: 3))
        manual.tap()
        type(app, into: app.textFields["manualAmount"], "1480")
        type(app, into: app.textFields["manualDescription"], "Ramen")
        chooseMenu(app, "manualCurrency", "日元 JPY")
        app.chooseManualPayment("OCBC · 银行卡")
        let notice = app.descendants(matching: .any)["manualCurrencyNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertTrue(notice.label.contains("待补充"), notice.label)
        XCTAssertTrue(app.buttons["manualSave"].isEnabled)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))

        // The card balance has not moved; the card shows "1 笔待补充".
        app.navigationBars.buttons["账户"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("SGD 100.00"), card.label)
        let pending = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountPending-")).firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        XCTAssertTrue(pending.label.contains("1 笔待补充"), pending.label)
        pending.tap()

        // 外币往来 opens on 待补充 because something is waiting.
        XCTAssertTrue(app.navigationBars["外币往来"].waitForExistence(timeout: 5))
        let segment = app.segmentedControls["foreignSegment"]
        XCTAssertTrue(segment.buttons["待补充"].isSelected)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "foreignRow-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("JPY 1,480.00") && row.label.contains("未补充"), row.label)
        row.tap()

        let charge = app.textFields["manualActualCharge"]
        XCTAssertTrue(charge.waitForExistence(timeout: 5))
        type(app, into: charge, "4.35")
        dismissKeyboard(app)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["外币往来"].waitForExistence(timeout: 5))
        segment.buttons["最近补充"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("SGD 4.35"), row.label)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("SGD 95.65"), card.label)
        XCTAssertFalse(pending.exists)
    }

    @MainActor
    private func chooseMenu(_ app: XCUIApplication, _ id: String, _ item: String) {
        dismissKeyboard(app)
        let option = app.buttons[item].firstMatch
        for _ in 0..<3 where !option.exists {
            app.buttons[id].tap()
            _ = option.waitForExistence(timeout: 3)
        }
        option.tap()
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.toolbars.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func type(_ app: XCUIApplication, into field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        for _ in 0..<2 where !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText(text)
    }

    @MainActor
    private func replace(_ app: XCUIApplication, _ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let current = field.value as? String ?? ""
        // The same sequence as AccountManagementUITests.replace: focus this
        // field first, then put the caret after the existing "0.00".
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
        XCTAssertEqual(field.value as? String, text)
    }
}
