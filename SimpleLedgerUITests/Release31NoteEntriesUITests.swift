import XCTest

/// 3.1「按原文记账」一条原文记多笔：再加一笔、一次只展开一笔、缺项时什么都不存、全部填好一起保存。
final class Release31NoteEntriesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testTwoEntriesFromOneNoteSaveTogether() {
        let app = launchApp()
        let memo = "NoteEntries 午饭 6.5，顺便买了瓶水 1.2"
        saveMemo(memo, in: app)
        app.tapHomeHistory()
        openFill(memo, in: app)

        // Nothing filled: Save only shows what is missing.
        app.buttons["manualSave"].tap()
        let needed = app.staticTexts["noteEntryStillNeeded"]
        XCTAssertTrue(needed.waitForExistence(timeout: 3))
        XCTAssertTrue(needed.label.contains("还差：金额、分类、内容、支付方式"), needed.label)
        XCTAssertTrue(app.navigationBars["按原文记账"].exists)
        capture(app, "05c-single-missing")

        fill(app, amount: "6.5", description: "午饭", category: "正餐")
        XCTAssertTrue(needed.waitForNonExistence(timeout: 3))

        addEntry(app)
        XCTAssertEqual(app.buttons["manualSave"].label, "保存（2 笔）")
        let firstRow = app.buttons["noteEntryRow"].firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 3))
        XCTAssertTrue(firstRow.label.contains("正餐"), firstRow.label)

        // A third entry can be removed again at once.
        addEntry(app)
        XCTAssertEqual(app.buttons["manualSave"].label, "保存（3 笔）")
        app.buttons["删除第 3 笔"].tap()
        XCTAssertEqual(app.buttons["manualSave"].label, "保存（2 笔）")

        // Entry 2 is still empty: saving keeps everything and points at it.
        app.buttons["manualSave"].tap()
        XCTAssertTrue(needed.waitForExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["按原文记账"].exists)
        capture(app, "05c-entry2-missing")

        fill(app, amount: "1.2", description: "水", category: "饮料零食")
        // The note stays pinned however far the form scrolls.
        app.swipeUp()
        XCTAssertTrue(app.descendants(matching: .any)["manualSourceText"].isHittable)
        capture(app, "05d-scrolled")
        app.buttons["manualSave"].tap()

        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(memoRow(memo, in: app).waitForNonExistence(timeout: 5))
        for _ in 0..<5 where !app.buttons["rawEntryMore"].isHittable { app.swipeDown() }
        app.buttons["rawEntryMore"].tap()
        app.buttons["rawEntryShowApproved"].tap()
        let approved = memoRow(memo, in: app)
        XCTAssertTrue(approved.waitForExistence(timeout: 5))
        XCTAssertTrue(approved.label.contains("已确认入账"), approved.label)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func addEntry(_ app: XCUIApplication) {
        let button = app.buttons["noteAddEntry"]
        for _ in 0..<8 where !(button.exists && button.isHittable) { app.swipeUp() }
        button.tap()
    }

    @MainActor
    private func fill(_ app: XCUIApplication, amount: String, description: String, category: String) {
        let amountField = app.textFields["manualAmount"]
        for _ in 0..<4 where !amountField.isHittable { app.swipeDown() }
        amountField.tap()
        amountField.typeText(amount)
        let text = app.textFields["manualDescription"]
        text.tap()
        text.typeText(description)
        if app.toolbars.buttons["完成"].firstMatch.exists { app.toolbars.buttons["完成"].firstMatch.tap() }
        app.tapClearOfNoteCard(app.buttons["manualCategory"])
        XCTAssertTrue(app.buttons[category].waitForExistence(timeout: 3))
        app.buttons[category].tap()
        app.chooseManualPayment("未指定账户")
    }

    @MainActor
    private func openFill(_ memo: String, in app: XCUIApplication) {
        let row = memoRow(memo, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["rawEntrySheetManualFill"].waitForExistence(timeout: 5))
        app.buttons["rawEntrySheetManualFill"].tap()
        XCTAssertTrue(app.navigationBars["按原文记账"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launchApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func saveMemo(_ memo: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func memoRow(_ memo: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label BEGINSWITH %@", memo)).firstMatch
    }
}

extension XCUIApplication {
    /// 3.1: the note card stays pinned at the top of 按原文记账 and the form
    /// scrolls under it; bring a row out from under the card before tapping.
    @MainActor
    func tapClearOfNoteCard(_ element: XCUIElement) {
        let card = descendants(matching: .any)["manualSourceText"]
        for _ in 0..<4 where card.exists && element.frame.minY < card.frame.maxY + 24 {
            swipeDown()
        }
        element.tap()
    }
}
