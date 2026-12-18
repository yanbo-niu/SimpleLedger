import XCTest

final class Release30AccountEditorUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// 3.0: swiping a non-primary currency line left reveals the system
    /// destructive "删除" action, which removes the line without confirmation.
    @MainActor
    func testSwipingACurrencyLineRemovesIt() {
        let app = openNewCashAccountWithYen()
        swipeAndRemoveYen(app)
        XCTAssertTrue(app.textFields["accountInitialBalance"].exists, "The first line stays.")
    }

    /// 2026-11-23: a transport card holds one currency. Switching from cash is
    /// refused while another line holds money; afterwards the page offers no
    /// extra currency and lists the only currency as its primary currency.
    @MainActor
    func testTransportCardKeepsOneCurrency() {
        let app = openNewCashAccountWithYen()
        let yenField = app.textFields["accountInitialBalance-JPY"]
        for _ in 0..<3 where !app.keyboards.firstMatch.exists {
            yenField.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        }
        for _ in 0..<6 { yenField.typeText(XCUIKeyboardKey.delete.rawValue) }
        for character in "5000" { yenField.typeText(String(character)) }
        app.toolbars.buttons["完成"].tap()

        app.buttons["accountType-transportCard"].tap()
        let alert = app.alerts["无法切换类型"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts.element(boundBy: 1).label.contains("JPY 还有余额"))
        alert.buttons["好"].tap()
        XCTAssertTrue(yenField.exists, "Nothing changes when the switch is refused.")
        XCTAssertTrue(app.buttons["accountType-cash"].isSelected)

        swipeAndRemoveYen(app)
        app.buttons["accountType-transportCard"].tap()
        XCTAssertTrue(app.buttons["accountType-transportCard"].isSelected)
        XCTAssertTrue(app.buttons["accountPrimaryCurrency"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["accountAddCurrency"].exists)
        XCTAssertTrue(app.staticTexts["“交通卡”类账户只有这一个币种。建好后不能改，选错了请删除账户重建。"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '左滑一行直接删除'")).firstMatch.exists)
    }

    @MainActor
    private func openNewCashAccountWithYen() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        let button = app.navigationBars.buttons["账户"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        app.buttons["accountAdd"].tap()
        app.buttons["accountType-cash"].tap()
        let add = app.buttons["accountAddCurrency"]
        let yen = app.buttons["日元 JPY"]
        for _ in 0..<3 where !yen.exists { add.tap(); _ = yen.waitForExistence(timeout: 3) }
        yen.tap()
        XCTAssertTrue(app.textFields["accountInitialBalance-JPY"].waitForExistence(timeout: 3))
        sleep(1) // let the menu finish closing
        return app
    }

    @MainActor
    private func swipeAndRemoveYen(_ app: XCUIApplication) {
        let field = app.textFields["accountInitialBalance-JPY"]
        let from = field.coordinate(withNormalizedOffset: CGVector(dx: -0.2, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -120, dy: 0)))
        let remove = app.buttons["accountRemoveCurrency-JPY"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }
}
