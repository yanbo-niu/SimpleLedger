import XCTest

/// 3.0 first launch after an upgrade: the one-time old-records clearing page.
final class Release30ClearUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testFirstLaunchAsksOnceClearsOldRecordsAndKeepsTheBalance() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage30-clear-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        let explanation = app.descendants(matching: .any)["clearOldRecordsExplanation"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 10))
        XCTAssertTrue(explanation.label.contains("不能恢复"))
        XCTAssertFalse(app.navigationBars["简记"].exists, "Nothing else is usable before the choice.")
        app.buttons["clearOldRecordsStart"].tap()
        let confirm = app.buttons.matching(identifier: "clearOldRecordsConfirm").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 10))

        app.navigationBars.buttons["账户"].tap()
        let bank = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch
        XCTAssertTrue(bank.waitForExistence(timeout: 5))
        XCTAssertTrue(bank.label.contains("新币余额 SGD 94.20"), bank.label)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.openLedger()
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", "Old lunch")).firstMatch.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 10))
        XCTAssertFalse(explanation.exists, "Asked only once.")
    }
}
