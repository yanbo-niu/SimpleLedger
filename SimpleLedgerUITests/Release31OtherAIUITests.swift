import XCTest

/// 3.1「其他 AI」：轻点按钮复制提示词、回到 App 后自动读结果进待确认；不对的内容只提示。
/// 剪贴板用调试版的替身（`-stage32-clipboard-return`），不弹系统“允许粘贴”。
final class Release31OtherAIUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCopyLeaveAndComeBackAddsTheRowsToReview() {
        let memo = "OtherAI 奶茶 5.2 现金"
        let app = launchApp(clipboardReturn: "Here you go:\\n```\\nsource_id,type,amount,content\\n{NOTE},expense,5.2,奶茶\\n```")
        saveMemo(memo, in: app)
        app.tapHomeHistory()
        XCTAssertTrue(memoRow(memo, in: app).waitForExistence(timeout: 5))

        let button = app.buttons["rawEntryOtherAI"]
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        XCTAssertEqual(button.label, "其他 AI")
        let transcribeAll = app.buttons["rawEntryTranscribeAll"]
        let before = (button.frame, transcribeAll.frame)
        button.tap()
        XCTAssertEqual(button.label, "已复制提示词")
        // The copied state never moves the buttons.
        XCTAssertEqual(button.frame, before.0)
        XCTAssertEqual(transcribeAll.frame, before.1)

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()

        let toast = app.descendants(matching: .any)["otherAIToast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertTrue(toast.label.contains("已加入待确认 1 笔，原文已转录"), toast.label)
        XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].buttons["待确认"].isSelected)
        XCTAssertTrue(app.staticTexts["奶茶"].waitForExistence(timeout: 3))
        // The note left 未转录.
        app.segmentedControls["rawEntryHistoryFilter"].buttons["未转录"].tap()
        XCTAssertTrue(memoRow(memo, in: app).waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testSomethingElseOnTheClipboardOnlyShowsAWarning() {
        let memo = "OtherAI 午饭 8"
        let app = launchApp(clipboardReturn: "Which account did you pay with?")
        saveMemo(memo, in: app)
        app.tapHomeHistory()
        let button = app.buttons["rawEntryOtherAI"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()

        let toast = app.descendants(matching: .any)["otherAIToast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertTrue(toast.label.contains("剪贴板里的内容不是简记要的格式，没有加入任何记录。"), toast.label)
        XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].buttons["未转录"].isSelected)
        XCTAssertTrue(memoRow(memo, in: app).exists)
    }

    /// 3.6: a broken row is named, and its note stays where it was.
    @MainActor
    func testABrokenRowSaysWhichRowAndWhy() {
        let memo = "OtherAI 香锅 9.3"
        let app = launchApp(clipboardReturn: "source_id,type,amount,content\\n{NOTE},expense,9.3,香锅,微辣")
        saveMemo(memo, in: app)
        app.tapHomeHistory()
        let button = app.buttons["rawEntryOtherAI"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        let alert = app.alerts["有几行没能加入"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '第 1 行（OtherAI 香锅 9.3）'")).firstMatch.exists)
        add(XCTAttachment(screenshot: app.screenshot()))
        alert.buttons["好"].tap()
        XCTAssertTrue(memoRow(memo, in: app).waitForExistence(timeout: 3))
    }

    @MainActor
    func testSelectModeHasTheButtonForSelectedNotesOnly() {
        let app = launchApp(clipboardReturn: "x")
        saveMemo("OtherAI 选择 1", in: app)
        app.tapHomeHistory()
        app.buttons["rawEntrySelect"].tap()
        let button = app.buttons["rawEntryOtherAI"]
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        XCTAssertFalse(button.isEnabled)
        memoRow("OtherAI 选择 1", in: app).tap()
        XCTAssertTrue(button.isEnabled)
        XCTAssertLessThan(app.buttons["rawEntryDelete"].frame.maxX, button.frame.minX)
        XCTAssertLessThan(button.frame.maxX, app.buttons["rawEntryTranscribeSelected"].frame.minX)
    }

    @MainActor
    private func launchApp(clipboardReturn: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test",
                               "-stage32-clipboard-return", clipboardReturn]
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
