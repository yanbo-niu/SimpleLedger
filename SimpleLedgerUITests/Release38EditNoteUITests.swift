import XCTest

/// 3.8：在原文卡片里修改未转录的原文。
final class Release38EditNoteUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testEditSaveAndCancel() {
        let app = launchApp()
        saveMemo("EditNote lunch 5", in: app)
        app.tapHomeHistory()
        row("EditNote lunch 5", in: app).tap()
        openEditor(app)
        XCTAssertFalse(app.buttons["rawEntryEditSave"].isEnabled)

        // Cancel asks first, then changes nothing.
        let editor = app.textViews["rawEntryEditText"]
        editor.typeText("99")
        app.buttons["rawEntryEditCancel"].tap()
        app.alerts.buttons["放弃"].tap()
        XCTAssertEqual(sheetText(app), "EditNote lunch 5")

        // Blank text cannot be saved.
        openEditor(app)
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        XCTAssertFalse(app.buttons["rawEntryEditSave"].isEnabled)
        editor.typeText("EditNote dinner 8")
        keepScreenshot(app)
        app.buttons["rawEntryEditSave"].tap()
        XCTAssertEqual(sheetText(app), "EditNote dinner 8")
        keepScreenshot(app)

        // 自己填 opens with the new text; the note was not converted.
        app.buttons["rawEntrySheetManualFill"].tap()
        let source = app.descendants(matching: .any)["manualSourceText"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(source.label.contains("EditNote dinner 8"), source.label)
        app.navigationBars["按原文记账"].buttons["取消"].tap()
        XCTAssertTrue(row("EditNote dinner 8", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(row("EditNote lunch 5", in: app).exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow").count, 1)
    }

    @MainActor
    func testAFailedNoteLosesItsErrorAndConverts() {
        let app = launchApp()
        let memo = "Stage22 网络失败 午饭5.8"
        saveMemo(memo, in: app)
        app.tapHomeHistory()
        app.buttons["rawEntryTranscribeAll"].tap()
        let failed = app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS '转录失败'")).firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 10))
        failed.tap()
        openEditor(app)
        let editor = app.textViews["rawEntryEditText"]
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        editor.typeText("Fixed 5.8")
        app.buttons["rawEntryEditSave"].tap()
        XCTAssertEqual(sheetText(app), "Fixed 5.8")
        app.buttons["rawEntrySheetClose"].tap()
        let fixed = row("Fixed 5.8", in: app)
        XCTAssertTrue(fixed.waitForExistence(timeout: 5))
        XCTAssertFalse(fixed.label.contains("失败"), fixed.label)
        app.buttons["rawEntryTranscribeAll"].tap()
        XCTAssertTrue(fixed.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testEditIsGreyWhileConverting() {
        let app = launchApp(delay: 20)
        saveMemo("EditNote busy 5", in: app)
        saveMemo("EditNote idle 6", in: app)
        app.tapHomeHistory()
        app.buttons["rawEntryTranscribeAll"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntryTranscriptionProgress"].waitForExistence(timeout: 5))
        row("EditNote busy 5", in: app).tap()
        let edit = app.buttons["rawEntrySheetEdit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertFalse(edit.isEnabled)
    }

    /// Screenshots only: the English card and editor.
    @MainActor
    func testEnglishCardFits() {
        let app = launchApp(language: "en")
        saveMemo("EditNote lunch 5", in: app, done: "Done")
        app.buttons["homeHistoryButton"].tap()
        row("EditNote lunch 5", in: app).tap()
        let edit = app.buttons["rawEntrySheetEdit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertEqual(edit.label, "Edit")
        keepScreenshot(app)
        openEditor(app)
        XCTAssertEqual(app.buttons["rawEntryEditSave"].label, "Save")
        keepScreenshot(app)
    }

    @MainActor
    private func keepScreenshot(_ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func openEditor(_ app: XCUIApplication) {
        let edit = app.buttons["rawEntrySheetEdit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let editor = app.textViews["rawEntryEditText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        // Put the cursor at the end of the text.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    @MainActor
    private func sheetText(_ app: XCUIApplication) -> String {
        let text = app.descendants(matching: .any)["rawEntrySheetText"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        return (text.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? text.label
    }

    @MainActor
    private func launchApp(language: String = "zh-Hans", delay: Int? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_SG" : "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        if let delay { app.launchEnvironment["STAGE22_DELAY_SECONDS"] = String(delay) }
        app.launch()
        return app
    }

    @MainActor
    private func saveMemo(_ memo: String, in app: XCUIApplication, done: String = "完成") {
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        app.buttons[done].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func row(_ memo: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label BEGINSWITH %@", memo)).firstMatch
    }
}
