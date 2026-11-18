import XCTest

final class OpenAISettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSecureSaveModelReplacementRemovalAndRelaunch() {
        let app = launchIsolatedApp()
        openSettings(app)
        assertStatus(app, "未配置")
        enterGeneratedKey(app)
        selectModel(app, "gpt-5.4")
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "设置已保存到本机，尚未测试连接。")
        assertStatus(app, "已保存")
        assertKeyInputIsEmpty(app)
        attachClearedSettings(app, name: "Stage20 saved settings")

        app.terminate()
        app.launch()
        openSettings(app)
        assertStatus(app, "已保存")
        assertSelectedModel(app, "gpt-5.4")
        assertKeyInputIsEmpty(app)

        enterGeneratedKey(app)
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "设置已保存到本机，尚未测试连接。")
        assertStatus(app, "已保存")
        assertKeyInputIsEmpty(app)

        showRemovalConfirmation(app)
        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["移除"].firstMatch.waitForNonExistence(timeout: 3))
        assertStatus(app, "已保存")

        showRemovalConfirmation(app)
        app.buttons["移除"].firstMatch.tap()
        assertMessage(app, "API Key 已从本机移除。")
        assertStatus(app, "未配置")
        XCTAssertFalse(app.buttons["openAIKeyRemove"].exists)
        app.terminate()
        app.launch()
        openSettings(app)
        assertStatus(app, "未配置")
        assertSelectedModel(app, "gpt-5.4")
        assertKeyInputIsEmpty(app)
    }

    @MainActor
    func testMissingCredentialsDiscardedDraftAndOfflineConnection() {
        let app = launchIsolatedApp()
        openSettings(app)
        app.buttons["openAIConnectionTest"].tap()
        assertMessage(app, "请先输入并保存 API Key。")
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "请先输入 API Key。")
        assertStatus(app, "未配置")

        enterGeneratedKey(app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openSettings(app)
        assertKeyInputIsEmpty(app)
        assertStatus(app, "未配置")

        enterGeneratedKey(app)
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "设置已保存到本机，尚未测试连接。")
        assertKeyInputIsEmpty(app)
        selectModel(app, "gpt-5.4")
        app.buttons["openAIConnectionTest"].tap()
        assertMessage(app, "请先保存设置，再测试连接。")
        // Saving with a blank SecureField preserves the existing credential.
        app.buttons["openAISettingsSave"].tap()
        assertStatus(app, "已保存")
        app.buttons["openAIConnectionTest"].tap()
        assertMessage(app, "无法连接网络，请检查网络连接后重试。")
        assertStatus(app, "已保存")
        assertKeyInputIsEmpty(app)
        attachClearedSettings(app, name: "Stage20 connection failure")

        showRemovalConfirmation(app)
        app.buttons["移除"].firstMatch.tap()
        assertStatus(app, "未配置")
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage07-empty-ledger-test", "-stage20-settings-test"]
        app.launchEnvironment["STAGE20_SETTINGS_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        // Settings home → "API Key" row → provider, key and model page.
        // UI-02 (2.10): right after "back" the pop animation is still running;
        // wait for it instead of tapping into the transition.
        if !app.navigationBars["设置"].waitForExistence(timeout: 3) {
            let button = app.navigationBars.buttons["设置"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        }
        let link = app.buttons["openAIKeyLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: link)
        _ = XCTWaiter.wait(for: [ready], timeout: 3)
        link.tap()
        // A tap right after popping back can land during the transition; retry once.
        if !app.navigationBars["AI 服务"].waitForExistence(timeout: 3), link.exists, link.isHittable { link.tap() }
        XCTAssertTrue(app.navigationBars["AI 服务"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["openAIKeyInput"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func enterGeneratedKey(_ app: XCUIApplication) {
        let input = app.secureTextFields["openAIKeyInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        // Right after a push the field exists before it is hittable; wait for
        // the transition instead of swiping, which can disturb the push.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: input)
        if XCTWaiter.wait(for: [hittable], timeout: 3) != .completed { app.swipeDown() }
        input.tap()
        // UI-02 (2.10): on a reopened page the first taps can land before the
        // field accepts focus. Wait for the keyboard itself, retrying the tap,
        // then type into the focused field rather than re-resolving the element.
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<4 where !keyboard.waitForExistence(timeout: 2) {
            input.tap()
        }
        XCTAssertTrue(keyboard.exists, "API Key 输入框未获得键盘")
        // Return dismisses the keyboard so it never covers the Save button.
        app.typeText(UUID().uuidString + UUID().uuidString + "\n")
        let done = app.buttons["完成"]
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func assertKeyInputIsEmpty(_ app: XCUIApplication) {
        let input = app.secureTextFields["openAIKeyInput"]
        let value = input.value as? String ?? ""
        // Check only the Boolean so a failed assertion never prints a key value.
        XCTAssertTrue(value.isEmpty || value == input.placeholderValue)
    }

    @MainActor
    private func assertStatus(_ app: XCUIApplication, _ status: String) {
        let row = app.descendants(matching: .any).matching(identifier: "openAIKeyStatus").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        // LabeledContent combines its title and value into one accessibility
        // element; verify the status on that specific row after state updates.
        let expectedStatus = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", status, status)
        let expectation = XCTNSPredicateExpectation(predicate: expectedStatus, object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed)
    }

    @MainActor
    private func assertMessage(_ app: XCUIApplication, _ message: String) {
        let text = app.staticTexts["openAISettingsMessage"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.label, message)
    }

    @MainActor
    private func selectModel(_ app: XCUIApplication, _ model: String) {
        // 2.11: OpenAI models come from a list instead of a text field.
        let picker = app.buttons["openAIModelPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        if !picker.isHittable { app.swipeDown() }
        picker.tap()
        let option = app.buttons[model].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        option.tap()
        assertSelectedModel(app, model)
    }

    @MainActor
    private func assertSelectedModel(_ app: XCUIApplication, _ model: String) {
        let field = app.textFields["openAIModelInput"]
        let picker = app.buttons["openAIModelPicker"]
        let either = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in field.exists || picker.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [either], timeout: 3), .completed)
        if field.exists {
            XCTAssertEqual(field.value as? String, model)
        } else {
            let text = picker.label + " " + String(describing: picker.value ?? "")
            XCTAssertTrue(text.contains(model), text)
        }
    }

    @MainActor
    func testProviderSwitchUsesItsOwnKeyAndDefaultModel() {
        let app = launchIsolatedApp()
        openSettings(app)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "记账文本会发送给所选服务商")).firstMatch.exists)
        enterGeneratedKey(app)
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "设置已保存到本机，尚未测试连接。")

        let picker = app.buttons["aiProviderPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.tap()
        let deepSeek = app.buttons["DeepSeek"].firstMatch
        XCTAssertTrue(deepSeek.waitForExistence(timeout: 3))
        deepSeek.tap()
        assertSelectedModel(app, "deepseek-flash")
        assertStatus(app, "未配置")
        enterGeneratedKey(app)
        app.buttons["openAISettingsSave"].tap()
        assertMessage(app, "设置已保存到本机，尚未测试连接。")
        assertStatus(app, "已保存")

        app.terminate()
        app.launch()
        openSettings(app)
        assertSelectedModel(app, "deepseek-flash")
        assertStatus(app, "已保存")
        attachClearedSettings(app, name: "2.2 DeepSeek provider")
    }

    @MainActor
    private func showRemovalConfirmation(_ app: XCUIApplication) {
        let remove = app.buttons["openAIKeyRemove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        if !remove.isHittable { app.swipeUp() }
        remove.tap()
        XCTAssertTrue(app.buttons["移除"].firstMatch.waitForExistence(timeout: 3))
    }

    @MainActor
    private func attachClearedSettings(_ app: XCUIApplication, name: String) {
        assertKeyInputIsEmpty(app)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
