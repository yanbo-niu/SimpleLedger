import XCTest

/// 3.4（2026-12-21 用户要求）：主页输入框的灰色提示写明该包含哪些内容，中英文都要在默认字号下完整显示。
final class Release34UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testHomeHintFitsInChinese() {
        checkHint(language: "zh-Hans", locale: "zh_Hans_SG",
                  expected: "请写上：金额、币种、付款账户 买了什么／在哪买 例如：麻辣香锅 9.3新币 DBS卡")
    }

    @MainActor
    func testHomeHintFitsInEnglish() {
        checkHint(language: "en", locale: "en_SG",
                  expected: "Include: amount, currency, account, what or where e.g. Mala hotpot 9.3 SGD DBS card")
    }

    @MainActor
    private func checkHint(language: String, locale: String, expected: String) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.placeholderValue?.replacingOccurrences(of: "\n", with: " "), expected)
        // The box stays inside the screen and the hint is only a hint: saving stays off until text is typed.
        XCTAssertLessThanOrEqual(input.frame.maxX, app.windows.firstMatch.frame.maxX)
        XCTAssertFalse(app.buttons["rawEntrySave"].isEnabled)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "release34-home-hint-\(language)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
