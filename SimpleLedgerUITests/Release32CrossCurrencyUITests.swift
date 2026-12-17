import XCTest

/// 3.2 (用户 2026-12-17): in 编辑候选, an SGD spend paid from a CNY "其他"
/// account takes the account change in CNY; "same amount" goes away.
/// Uses the DEBUG-only parser (two SGD candidates, no account) and a UUID store.
final class Release32CrossCurrencyUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAnOtherAccountInAnotherCurrencyTakesTheChangeInItsOwnCurrency() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        // A "其他" account holding only CNY.
        app.navigationBars.buttons["账户"].tap()
        app.buttons["accountAdd"].tap()
        type(app, into: app.textFields["accountName"], "WeChat")
        app.buttons["accountType-other"].tap()
        chooseMenu(app, "accountPrimaryCurrency", "人民币 CNY")
        let balance = app.textFields["accountInitialBalance"]
        // The field starts with "0" after the cursor: typing 500 gives 5000.
        type(app, into: balance, "500")
        app.toolbars.buttons["完成"].firstMatch.tap()
        app.buttons["accountSave"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("CNY 5,000.00"), row.label)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Transcribe a memo: the test parser gives SGD 5.80 lunch without an account.
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Stage32 咖喱饭 午饭")
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
        app.tapHomeHistory()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        app.swipeTranscribeFirst()
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: filter)
        waitForExpectations(timeout: 10)
        let pending = filter.buttons["待确认"]
        for _ in 0..<10 where !(pending.exists && pending.isHittable) { app.swipeDown() }
        pending.tap()

        let edit = app.buttons["candidateEdit0"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.navigationBars["编辑候选"].waitForExistence(timeout: 5))
        chooseMenu(app, "candidatePayment", "账户")
        chooseMenu(app, "candidateMovementAccount0", "WeChat · 其他")

        let amount = app.textFields["candidateMovementAmount0"]
        scrollTo(amount, in: app)
        XCTAssertFalse(app.switches["candidateSameAmount"].exists, "Two currencies are never the same amount.")
        XCTAssertTrue(app.staticTexts["账户 1 变化（CNY）"].exists)
        XCTAssertTrue(amount.isEnabled)
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        amount.typeText("29.99")
        app.toolbars.buttons["完成"].firstMatch.tap()
        app.buttons["candidateSave"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))

        let approve = app.buttons["candidateApprove"]
        scrollTo(approve, in: app)
        XCTAssertEqual(approve.label, "确认 2 笔")
        approve.tap()
        XCTAssertTrue(app.buttons["pendingUndoApproval"].waitForExistence(timeout: 3))

        // Back to accounts: WeChat lost exactly CNY 29.99.
        for _ in 0..<5 where !app.navigationBars["简记"].exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        app.navigationBars.buttons["账户"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("CNY 4,970.01"), row.label)
    }

    @MainActor
    private func chooseMenu(_ app: XCUIApplication, _ id: String, _ item: String) {
        if app.toolbars.buttons["完成"].firstMatch.exists { app.toolbars.buttons["完成"].firstMatch.tap() }
        let picker = app.buttons[id].firstMatch
        scrollTo(picker, in: app)
        let option = app.buttons[item].firstMatch
        for _ in 0..<3 where !option.exists {
            picker.tap()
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

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeDown() }
        XCTAssertTrue(element.exists && element.isHittable, "无法显示 \(element.identifier)")
    }
}
