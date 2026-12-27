import XCTest

/// 3.10 首页补记卡片和小补记页：两天前开启提醒，一张余额 SGD 10.00 的交通卡。
final class Release310TransportCardUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(daysOn: Int?, english: Bool = false, largeText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test"]
            + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"] : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_SG"])
            + (largeText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        if let daysOn { app.launchEnvironment["STAGE310_DAYS_ON"] = "\(daysOn)" }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["homeHistoryButton"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func card(_ app: XCUIApplication) -> XCUIElement { app.buttons["homeTransportFareCard"] }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func frames(_ app: XCUIApplication) -> [CGRect] {
        ["homeTitle", "transactionInput", "rawEntrySave", "homeYesterdayRow", "homeForeignRow", "homeHistoryButton", "homeManualEntryButton"]
            .map { app.descendants(matching: .any)[$0].firstMatch.frame }
    }

    @MainActor
    func testCardFillsTheOldestDayThenTheNextAndMovesNothing() {
        let plain = launch(daysOn: nil)
        XCTAssertFalse(card(plain).exists)
        let before = frames(plain)
        plain.terminate()

        let app = launch(daysOn: 2)
        XCTAssertTrue(card(app).waitForExistence(timeout: 10))
        XCTAssertEqual(frames(app), before)
        XCTAssertFalse(card(app).frame.intersects(app.buttons["homeManualEntryButton"].frame))
        XCTAssertTrue(card(app).isHittable)
        attach(app, "card")

        // The older day first: an amount over the balance saves nothing.
        XCTAssertFalse(card(app).label.contains("昨天"))
        card(app).tap()
        let amount = app.textFields["transportFareAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transportFareSave"].isEnabled)
        attach(app, "sheet")
        amount.tap()
        amount.typeText("32")
        attach(app, "sheet keyboard")
        app.buttons["transportFareSave"].tap()
        XCTAssertTrue(app.alerts["无法保存"].waitForExistence(timeout: 5))
        app.alerts.buttons["好"].tap()
        // Behind the last digit, so the old amount is really deleted.
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        amount.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "3.2")
        app.buttons["transportFareSave"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))

        // Then yesterday, settled without a record.
        let yesterday = app.buttons.matching(NSPredicate(format: "identifier == 'homeTransportFareCard' AND label CONTAINS '昨天'")).firstMatch
        XCTAssertTrue(yesterday.waitForExistence(timeout: 5))
        yesterday.tap()
        XCTAssertTrue(app.buttons["transportFareSkip"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["transportFareSkip"].label, "那天没坐车")
        app.buttons["transportFareSkip"].tap()
        XCTAssertTrue(card(app).waitForNonExistence(timeout: 5))
        XCTAssertEqual(frames(app), before)

        // The saved fare is an ordinary expense that moved the balance.
        app.buttons["toolbar-accounts"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '6.80'")).firstMatch.waitForExistence(timeout: 5)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS '6.80'")).firstMatch.exists)
    }

    @MainActor
    func testTypedAmountAsksBeforeClosing() {
        let app = launch(daysOn: 1)
        XCTAssertTrue(card(app).waitForExistence(timeout: 10))
        card(app).tap()
        let amount = app.textFields["transportFareAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        // Like on a phone: the keyboard is up and settled before typing. With a
        // hardware keyboard it would only rise during the next tap.
        if !app.keys["3"].waitForExistence(timeout: 3) {
            app.buttons["keyboardDone"].tap()
            amount.tap()
        }
        XCTAssertTrue(app.keys["3"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        for key in ["3", ".", "2"] { app.keys[key].tap() }
        XCTAssertEqual(amount.value as? String, "3.2")
        attach(app, "typing")
        app.buttons["transportFareSkip"].tap()
        attach(app, "after skip")
        XCTAssertTrue(app.alerts["放弃已填的内容？"].waitForExistence(timeout: 5))
        app.alerts.buttons["继续填写"].tap()
        XCTAssertEqual(amount.value as? String, "3.2")
        app.buttons["取消"].tap()
        XCTAssertTrue(app.alerts["放弃已填的内容？"].waitForExistence(timeout: 5))
        app.alerts.buttons["放弃"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card(app).exists)
    }

    @MainActor
    func testEnglishAndLargeText() {
        let app = launch(daysOn: 2, english: true)
        XCTAssertTrue(card(app).waitForExistence(timeout: 10))
        XCTAssertTrue(card(app).label.contains("not recorded"))
        attach(app, "en card")
        card(app).tap()
        XCTAssertTrue(app.buttons["transportFareSkip"].waitForExistence(timeout: 5))
        attach(app, "en sheet")
        app.terminate()

        let large = launch(daysOn: 2, largeText: true)
        for _ in 0..<8 where !(card(large).exists && card(large).isHittable) { large.swipeUp() }
        XCTAssertTrue(card(large).isHittable)
        attach(large, "large card")
        card(large).tap()
        XCTAssertTrue(large.textFields["transportFareAmount"].waitForExistence(timeout: 5))
        attach(large, "large sheet")
    }
}
