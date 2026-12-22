import XCTest

/// 3.4（2026-12-21 用户要求）：主页输入框的灰色提示写明该包含哪些内容，中英文都要在默认字号下完整显示。
/// 3.5（2026-12-22 用户要求）：“请写上”一行输入时也保留，只隐藏例子。
final class Release34UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testHomeHintFitsInChinese() {
        checkHint(language: "zh-Hans", locale: "zh_Hans_SG",
                  hint: "请写上：消费了什么、金额、币种、付款账户", example: "例如：麻辣香锅 9.3新币 DBS卡")
    }

    @MainActor
    func testHomeHintFitsInEnglish() {
        checkHint(language: "en", locale: "en_SG",
                  hint: "Include: what, amount, currency, account", example: "e.g. Mala hotpot 9.3 SGD DBS card")
    }

    @MainActor
    private func checkHint(language: String, locale: String, hint: String, example: String) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.placeholderValue, example)
        XCTAssertEqual(app.staticTexts["homeInputHint"].label, hint)
        // The box stays inside the screen and the hint is only a hint: saving stays off until text is typed.
        XCTAssertLessThanOrEqual(input.frame.maxX, app.windows.firstMatch.frame.maxX)
        XCTAssertFalse(app.buttons["rawEntrySave"].isEnabled)

        capture(app, "home-hint-\(language)")

        // 3.5: typing hides only the example; what to include stays.
        input.tap()
        input.typeText("12.5 lunch")
        XCTAssertTrue(app.staticTexts["homeInputHint"].isHittable)
        XCTAssertEqual(app.staticTexts["homeInputHint"].label, hint)
        XCTAssertEqual(input.value as? String, "12.5 lunch")
        capture(app, "home-hint-typing-\(language)")
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
