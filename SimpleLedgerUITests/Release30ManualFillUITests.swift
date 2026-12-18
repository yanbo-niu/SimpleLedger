import XCTest

/// 3.0（2026-11-29）：未转录记录「按原文自己填」——轻点弹出原文卡片、左滑「自己填」、取消不变。
final class Release30ManualFillUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testTapShowsFullMemoAndFillingItMovesItToApproved() {
        let app = launchApp()
        let memo = "ManualFill 周末买了两本书 45.9 刷的银行卡2，顺便买了一杯咖啡"
        saveMemo(memo, in: app)
        app.tapHomeHistory()

        let row = memoRow(memo, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["rawEntrySheetManualFill"].waitForExistence(timeout: 5))
        let fullText = app.descendants(matching: .any)["rawEntrySheetText"]
        XCTAssertTrue(fullText.exists)
        XCTAssertTrue(fullText.label.contains(memo) || app.staticTexts[memo].exists, fullText.label)
        XCTAssertTrue(app.buttons["rawEntrySheetTranscribe"].exists)
        XCTAssertTrue(app.buttons["rawEntrySheetDelete"].exists)
        app.buttons["rawEntrySheetManualFill"].tap()

        XCTAssertTrue(app.navigationBars["按原文记账"].waitForExistence(timeout: 5))
        let source = app.descendants(matching: .any)["manualSourceText"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        XCTAssertTrue(source.label.contains(memo), source.label)
        type(app, into: app.textFields["manualAmount"], "45.9")
        type(app, into: app.textFields["manualDescription"], "Books")
        if app.toolbars.buttons["完成"].firstMatch.exists { app.toolbars.buttons["完成"].firstMatch.tap() }
        // 3.1: on this page category and payment method start empty and must be picked.
        app.tapClearOfNoteCard(app.buttons["manualCategory"])
        XCTAssertTrue(app.buttons["日常购物"].waitForExistence(timeout: 3))
        app.buttons["日常购物"].tap()
        app.chooseManualPayment("未指定账户")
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
    func testSwipeFillThenCancelKeepsTheMemoUntranscribed() {
        let app = launchApp()
        let memo = "ManualFill 奶茶 5.2 现金"
        saveMemo(memo, in: app)
        app.tapHomeHistory()

        let row = memoRow(memo, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let fill = app.buttons["rawEntrySwipeManualFill"].firstMatch
        for _ in 0..<3 where !fill.exists { row.swipeLeft() }
        XCTAssertTrue(fill.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["rawEntryTranscribeSingle"].exists)
        XCTAssertLessThan(fill.frame.minX, app.buttons["rawEntryTranscribeSingle"].frame.minX)
        fill.tap()

        XCTAssertTrue(app.navigationBars["按原文记账"].waitForExistence(timeout: 5))
        app.navigationBars["按原文记账"].buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(memoRow(memo, in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["轻点一条看完整原文 · 左滑可自己填、转录或删除\n点「选择」可批量处理"].exists)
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

    @MainActor
    private func type(_ app: XCUIApplication, into field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText(text)
    }
}
