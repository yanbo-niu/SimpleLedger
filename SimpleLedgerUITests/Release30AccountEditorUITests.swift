import XCTest

final class Release30AccountEditorUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// 3.0: swiping a non-primary currency line left reveals the system
    /// destructive "删除" action, which removes the line without confirmation.
    @MainActor
    func testSwipingACurrencyLineRemovesIt() {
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
        let field = app.textFields["accountInitialBalance-JPY"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        sleep(1)
        let from = field.coordinate(withNormalizedOffset: CGVector(dx: -0.2, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -120, dy: 0)))
        let remove = app.buttons["accountRemoveCurrency-JPY"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.textFields["accountInitialBalance"].exists, "The first line stays.")
    }
}
