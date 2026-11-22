import XCTest

/// 3.0 内部调整（2026-11-22）: the home ⓘ opens the AI 记账说明 sheet.
final class Release30GuideUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testInfoButtonOpensTheGuideWithoutMovingTheSaveButton() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        let info = app.buttons["homeAIGuide"]
        let save = app.buttons["rawEntrySave"]
        let note = app.staticTexts["只保存在本机 · 不调用 AI"]
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        XCTAssertTrue(note.exists)
        XCTAssertEqual(info.label, "AI 记账说明")
        // Same row: the icon sits between the note and the save button.
        XCTAssertGreaterThan(info.frame.minX, note.frame.maxX - 1)
        XCTAssertLessThan(info.frame.maxX, save.frame.minX)
        XCTAssertEqual(info.frame.midY, save.frame.midY, accuracy: 4)

        info.tap()
        XCTAssertTrue(app.navigationBars["AI 记账说明"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["什么时候会用 AI"].exists || app.staticTexts["什么时候会用 AI".uppercased()].exists)
        app.buttons["aiGuideDone"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 3))
    }
}
