import XCTest

/// Beta 版其余页面的新样子：账本、搜索、详情、外币往来、账户、记账、兑换／转账。
/// 只用示例数据，每次都是新的独立存储。
final class ReleaseChatPagesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(tab: String? = nil, english: Bool = false, dark: Bool = true, largest: Bool = false,
                        extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage-demo-recording", "-stage-beta-interface"]
            + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"]
                       : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"])
            + (largest ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []) + extra
        app.launchEnvironment = environment
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        if let tab {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 15))
            app.tabBars.buttons[tab].tap()
        }
        return app
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.appearance = .light }
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    func testLedgerCategorySearchAndDetail() {
        let app = launch(tab: "账本")
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        attach(app, "ledger today")
        app.buttons["range-month"].tap()
        XCTAssertTrue(app.buttons["range-month"].isSelected)
        XCTAssertTrue(any("summaryIncome-SGD", app).waitForExistence(timeout: 5))
        attach(app, "ledger month")
        let meal = app.buttons["summaryExpenseCategory-meal"].firstMatch
        let category = meal.exists ? meal : app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'summaryExpenseCategory-'")).firstMatch
        reveal(category, app)
        category.tap()
        XCTAssertTrue(any("categoryDetailTotal", app).waitForExistence(timeout: 5))
        attach(app, "category")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["ledgerSearch"].waitForExistence(timeout: 5))
        app.buttons["ledgerSearch"].tap()
        let field = app.textFields["ledgerSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("bus")
        XCTAssertEqual(app.staticTexts["ledgerSearchCount"].label, "找到 2 笔，全部日期")
        attach(app, "search")
        app.descendants(matching: .any).matching(identifier: "savedTransactionRow").firstMatch.tap()
        XCTAssertTrue(any("transactionDetailTitle", app).waitForExistence(timeout: 5))
        attach(app, "detail")
        app.buttons["transactionDetailEdit"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        attach(app, "edit")
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["ledgerSearchCancel"].waitForExistence(timeout: 5))
        app.buttons["ledgerSearchCancel"].tap()
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testSelectingInTheLedgerStillAsksBeforeDeleting() {
        let app = launch(tab: "账本")
        XCTAssertTrue(app.buttons["ledgerMore"].waitForExistence(timeout: 10))
        app.buttons["ledgerMore"].tap()
        app.buttons["ledgerSelect"].tap()
        let row = any("savedTransactionRow", app)
        reveal(row, app)
        row.tap()
        attach(app, "ledger selecting")
        app.buttons["ledgerDeleteSelected"].tap()
        XCTAssertTrue(app.buttons["保留全部"].waitForExistence(timeout: 5))
        attach(app, "ledger delete asked")
        app.buttons["保留全部"].tap()
        app.buttons["ledgerCancelSelection"].tap()
        XCTAssertTrue(row.exists)
    }

    @MainActor
    func testForeignEntryIsAskedInTheChatAndListed() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        let amount = app.textFields["manualAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        attach(app, "entry empty")
        amount.tap()
        amount.typeText("45")
        app.buttons["manualCurrency"].tap()
        app.buttons["人民币 CNY"].tap()
        let name = any("manualDescription", app)
        name.tap()
        name.typeText("Book")
        app.buttons["keyboardDone"].tap()
        let card = app.buttons["DBS Debit · 银行卡"]
        reveal(card, app)
        card.tap()
        XCTAssertTrue(card.isSelected)
        attach(app, "entry chips")
        app.swipeDown()
        XCTAssertTrue(any("manualActualCharge", app).waitForExistence(timeout: 5))
        attach(app, "entry foreign")
        app.buttons["manualSave"].tap()
        let later = app.buttons["还不知道"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        attach(app, "charge asked")
        later.tap()
        app.tabBars.buttons["账本"].tap()
        XCTAssertTrue(any("foreignEntry", app).waitForExistence(timeout: 5))
        attach(app, "ledger foreign")
        any("foreignEntry", app).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'foreignRow-'")).firstMatch
            .waitForExistence(timeout: 5))
        attach(app, "foreign")
    }

    @MainActor
    func testTransferSaysWhatHappens() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        XCTAssertTrue(app.buttons["manualType-exchange"].waitForExistence(timeout: 5))
        app.buttons["manualType-exchange"].tap()
        app.buttons["transferFromAccount"].tap()
        app.buttons["DBS Debit"].tap()
        app.buttons["transferToAccount"].tap()
        app.buttons["Cash"].tap()
        app.textFields["transferFromAmount"].tap()
        app.textFields["transferFromAmount"].typeText("100")
        app.buttons["keyboardDone"].tap()
        XCTAssertTrue(app.staticTexts["transferSummary"].label.contains("DBS Debit 减少 SGD 100.00，Cash 增加 SGD 100.00"))
        attach(app, "transfer")
        app.buttons["transferDate"].tap()
        XCTAssertTrue(any("transferDateCalendar", app).waitForExistence(timeout: 5))
        attach(app, "transfer date")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(any("chatPosted", app).waitForExistence(timeout: 5))
        attach(app, "transfer posted")
    }

    @MainActor
    func testAccountsKeepTheSwipeAndTheSync() {
        let app = launch(tab: "账户")
        let line = any("accountCurrentTotal-SGD", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        attach(app, "accounts")
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'accountLine-'")).firstMatch.swipeLeft()
        let adjust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'accountAdjust-'")).firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 5))
        attach(app, "accounts swipe")
        adjust.tap()
        let actual = app.textFields["adjustActualBalance"]
        XCTAssertTrue(actual.waitForExistence(timeout: 5))
        actual.tap()
        actual.typeText("100")
        attach(app, "adjust")
        app.buttons["adjustCancel"].tap()
        app.buttons["accountSyncBalances"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].tap()
        app.buttons["accountAdd"].tap()
        XCTAssertTrue(app.buttons["取消"].firstMatch.waitForExistence(timeout: 5))
        attach(app, "new account")
    }
}
