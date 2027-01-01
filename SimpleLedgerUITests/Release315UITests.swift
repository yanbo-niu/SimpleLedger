import XCTest

/// v3.15 聊天界面：新的账本页，用 App 里没有的币种买东西。只用示例数据。
final class Release315UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(tab: String? = nil, english: Bool = false, dark: Bool = true, largest: Bool = false,
                        extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage-demo-recording", "-stage-no-timecode",
                               "-stage-beta-interface", "-stage-chat-no-motion"]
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
    func testTheLedgerInEveryRange() {
        let app = launch(tab: "账本")
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        attach(app, "today")
        // One day is not named again above its records.
        XCTAssertTrue(app.staticTexts["明细"].exists)
        app.buttons["range-month"].tap()
        XCTAssertTrue(app.buttons["range-month"].isSelected)
        XCTAssertTrue(any("summaryIncome-SGD", app).waitForExistence(timeout: 5))
        attach(app, "month")
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'summaryExpenseCategory-'"))
        let all = app.buttons["ledgerAllCategories"]
        XCTAssertTrue(all.exists)
        XCTAssertEqual(tiles.count, 4)
        all.tap()
        XCTAssertEqual(all.label, "收起")
        XCTAssertGreaterThan(tiles.count, 4)
        attach(app, "month expanded")
        app.buttons["range-year"].tap()
        // Another range starts collapsed.
        XCTAssertTrue(all.label.hasPrefix("全部"))
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(app.staticTexts.matching(identifier: "ledgerDayTotal").firstMatch.waitForExistence(timeout: 5))
        attach(app, "records")
        app.swipeDown(velocity: .fast)
        app.buttons["range-custom"].tap()
        XCTAssertTrue(any("summaryStartDate", app).waitForExistence(timeout: 5))
        attach(app, "custom")
        app.buttons["summaryStartDate"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
        attach(app, "custom open")
        app.buttons["summaryStartDate"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["range-yesterday"].tap()
        attach(app, "yesterday")
    }

    @MainActor
    func testTheLedgerInEnglishAndLight() {
        let app = launch(tab: "Transactions", english: true, dark: false)
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        app.buttons["range-month"].tap()
        XCTAssertTrue(app.staticTexts["Categories"].waitForExistence(timeout: 5))
        attach(app, "english month")
        XCTAssertEqual(app.buttons["range-month"].label, "Month")
        app.swipeUp(velocity: .slow)
        attach(app, "english records")
    }

    @MainActor
    func testTheLedgerAtTheLargestText() {
        let app = launch(tab: "账本", largest: true)
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        attach(app, "largest top")
        for index in 1...3 {
            app.swipeUp(velocity: .slow)
            attach(app, "largest \(index)")
        }
    }

    /// USD 20, paid with a card that holds SGD: waiting, in no total, then counted in SGD.
    @MainActor
    func testAPurchaseInACurrencyTheAppDoesNotKeep() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        let amount = app.textFields["manualAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("20")
        app.buttons["manualCurrency"].tap()
        app.buttons["其他币种…"].tap()
        let dollar = app.buttons["outsideCurrency-USD"]
        XCTAssertTrue(dollar.waitForExistence(timeout: 5))
        attach(app, "currencies")
        dollar.tap()
        XCTAssertTrue(dollar.waitForNonExistence(timeout: 5))
        let name = any("manualDescription", app)
        name.tap()
        name.typeText("Claude")
        app.buttons["keyboardDone"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '实际扣款的账户'")).firstMatch.exists)
        attach(app, "usd entry")
        let card = app.buttons["DBS Debit · 银行卡"]
        reveal(card, app)
        card.tap()
        app.buttons["manualSave"].tap()
        let later = app.buttons["还不知道"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        later.tap()
        app.tabBars.buttons["账本"].tap()
        let waiting = any("awaitingEntry", app)
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        XCTAssertFalse(any("summaryExpense-USD", app).exists)
        attach(app, "usd waiting")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'savedTransactionRow' AND label CONTAINS 'Claude'")).firstMatch
        reveal(row, app)
        XCTAssertTrue(row.label.contains("USD") && row.label.contains("实际扣款未补充"), row.label)
        attach(app, "usd row")
        row.tap()
        let charge = any("manualActualCharge", app)
        XCTAssertTrue(charge.waitForExistence(timeout: 5))
        charge.tap()
        charge.typeText("27")
        app.buttons["keyboardDone"].tap()
        attach(app, "usd charge")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(charge.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("20.00") && row.label.contains("SGD 27.00"), row.label)
        XCTAssertFalse(waiting.exists)
        attach(app, "usd counted")
    }

    /// A note can be replied to until it is transcribed; then it has no menu and no swipe.
    @MainActor
    func testATranscribedNoteTakesNoReply() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage22-transcription-test", "-stage-beta-interface",
                               "-stage-chat-no-motion", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        let input = any("chatInput", app)
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText("lunch 5.8")
        app.buttons["chatSend"].tap()
        let note = app.staticTexts.matching(NSPredicate(format: "identifier == 'chatBubble' AND label == 'lunch 5.8'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["chatMenu-reply"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.15)).tap()
        XCTAssertTrue(app.buttons["chatMenu-reply"].waitForNonExistence(timeout: 5))
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 5))
        app.buttons["chatWay-api"].tap()
        XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        note.press(forDuration: 0.9)
        XCTAssertFalse(app.buttons["chatMenu-reply"].waitForExistence(timeout: 2))
        let start = note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)),
                    withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertFalse(any("chatComposing", app).waitForExistence(timeout: 2))
        attach(app, "transcribed note")
    }
}
