import XCTest

/// 3.0 stage 4: settings location, home location line, per-currency ledger.
final class Release30StatsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testLocationDrivesDefaultsAndTheLedgerKeepsCurrenciesApart() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        // One SGD spend recorded in Singapore.
        addSpend(app, amount: "5.80", description: "Coffee", currencyItem: nil)

        // Settings: 所在地 → 日本; the home line follows and JPY becomes the default.
        app.navigationBars.buttons["设置"].tap()
        let location = app.buttons["settingsLocation"]
        XCTAssertTrue(location.waitForExistence(timeout: 5))
        let japan = locationItem(app, "日本")
        for _ in 0..<3 where !japan.exists {
            location.tap()
            _ = japan.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(locationItem(app, "台湾").waitForExistence(timeout: 3))
        XCTAssertTrue(locationItem(app, "马来西亚").waitForExistence(timeout: 3))
        japan.tap()
        XCTAssertTrue(app.navigationBars["设置"].exists, "The page stays after choosing.")
        XCTAssertEqual(location.value as? String, "日本")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["homeDateLocation"].label.contains("日本"))
        addSpend(app, amount: "1480", description: "Ramen", currencyItem: nil, expectedCurrency: "JPY")

        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        let sgd = app.descendants(matching: .any)["summaryExpense-SGD"]
        let jpy = app.descendants(matching: .any)["summaryExpense-JPY"]
        XCTAssertTrue(sgd.waitForExistence(timeout: 5))
        XCTAssertEqual(sgd.value as? String, "SGD 5.80")
        XCTAssertEqual(jpy.value as? String, "JPY 1,480.00")

        let jpyButton = app.buttons["summaryCurrency-JPY"]
        for _ in 0..<3 where !(jpyButton.exists && jpyButton.isHittable) { app.swipeUp() }
        jpyButton.tap()
        let meal = app.descendants(matching: .any)["summaryExpenseCategory-meal"]
        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        XCTAssertEqual(meal.value as? String, "JPY 1,480.00")

        // 所在地 filter: only the Japan record remains.
        for _ in 0..<3 where !app.buttons["summaryLocation"].isHittable { app.swipeDown() }
        let japanFilter = locationItem(app, "日本")
        for _ in 0..<3 where !japanFilter.exists {
            app.buttons["summaryLocation"].tap()
            _ = japanFilter.waitForExistence(timeout: 3)
        }
        japanFilter.tap()
        XCTAssertTrue(jpy.waitForExistence(timeout: 3))
        XCTAssertFalse(sgd.exists)
        XCTAssertFalse(app.buttons["summaryCurrency-JPY"].exists, "One currency needs no buttons.")
    }

    /// Settings menu items read "日本" or "日本, 默认 JPY" (the subtitle may
    /// join the label); the ledger filter items read just the name.
    @MainActor
    private func locationItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    @MainActor
    private func addSpend(_ app: XCUIApplication, amount: String, description: String,
                          currencyItem: String?, expectedCurrency: String = "SGD") {
        let manual = app.buttons["手动记账"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()
        let currency = app.buttons["manualCurrency"]
        XCTAssertTrue(currency.waitForExistence(timeout: 3))
        XCTAssertTrue(currency.label.contains(expectedCurrency), currency.label)
        type(app, into: app.textFields["manualAmount"], amount)
        type(app, into: app.textFields["manualDescription"], description)
        let done = app.toolbars.buttons["完成"].firstMatch
        if done.exists { done.tap() }
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func type(_ app: XCUIApplication, into field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        for _ in 0..<2 where !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText(text)
    }
}
