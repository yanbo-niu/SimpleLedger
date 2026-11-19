import XCTest

/// 3.0 stage 2: the entry page's currency capsule (designs 02/03).
final class Release30EntryUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCashWithoutTheCurrencyBlocksSpendingOffersExchangeAndIncomeAddsIt() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        // A cash account holding only SGD.
        app.navigationBars.buttons["账户"].tap()
        app.buttons["accountAdd"].tap()
        type(app, into: app.textFields["accountName"], "Wallet")
        app.buttons["accountType-cash"].tap()
        app.buttons["accountSave"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-"))
            .firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let manual = app.buttons["手动记账"]
        XCTAssertTrue(manual.waitForExistence(timeout: 3))
        manual.tap()
        type(app, into: app.textFields["manualAmount"], "18")
        type(app, into: app.textFields["manualDescription"], "Milk tea")
        chooseMenu(app, "manualCurrency", "人民币 CNY")
        app.chooseManualPayment("Wallet · 现金")
        let notice = app.descendants(matching: .any)["manualCurrencyNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertTrue(notice.label.contains("不能记这笔支出"), notice.label)
        XCTAssertFalse(app.buttons["manualSave"].isEnabled)

        app.buttons["manualGoExchange"].tap()
        XCTAssertTrue(app.buttons["transferSave"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["transferToAccount"].label.contains("Wallet"))
        app.buttons["transferCancel"].tap()

        let income = app.segmentedControls["manualType"].buttons["个人收入"]
        for _ in 0..<4 where !(income.exists && income.isHittable) { app.swipeDown() }
        income.tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertTrue(notice.label.contains("保存后会给Wallet加上 CNY"), notice.label)
        XCTAssertTrue(app.buttons["manualSave"].isEnabled)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))

        app.navigationBars.buttons["账户"].tap()
        let wallet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch
        XCTAssertTrue(wallet.waitForExistence(timeout: 5))
        XCTAssertTrue(wallet.label.contains("CNY 18.00"), wallet.label)
    }

    @MainActor
    private func chooseMenu(_ app: XCUIApplication, _ id: String, _ item: String) {
        if app.toolbars.buttons["完成"].firstMatch.exists { app.toolbars.buttons["完成"].firstMatch.tap() }
        let option = app.buttons[item].firstMatch
        for _ in 0..<3 where !option.exists {
            app.buttons[id].tap()
            _ = option.waitForExistence(timeout: 3)
        }
        option.tap()
    }

    @MainActor
    private func type(_ app: XCUIApplication, into field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText(text)
    }
}
