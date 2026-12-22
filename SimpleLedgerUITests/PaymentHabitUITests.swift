import XCTest

final class PaymentHabitUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testHabitTogglePersistsAndClearPreservesSavedOriginal() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG", "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("Payment memory original preserved")
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.staticTexts["原文已保存到本机，尚未入账"].waitForExistence(timeout: 5))
        openSettings(app)
        let toggle = app.switches["paymentHabitToggle"]
        reveal(toggle, app: app)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.terminate(); app.launch()
        openSettings(app)
        reveal(toggle, app: app)
        XCTAssertEqual(toggle.value as? String, "0")
        let clear = app.buttons["paymentHabitClear"]
        reveal(clear, app: app)
        clear.tap()
        let message = app.staticTexts["paymentHabitMessage"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.label, "支付习惯已清除，原有交易和账户均保留。")
        reveal(toggle, app: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Payment habit controls"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate(); app.launch()
        openSettings(app)
        reveal(toggle, app: app)
        XCTAssertEqual(toggle.value as? String, "1")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tapHomeHistory()
        XCTAssertTrue(app.staticTexts["Payment memory original preserved"].waitForExistence(timeout: 5))
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons["设置"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
    }

    @MainActor private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<5 {
            if element.exists && element.isHittable && element.frame.minY > 140 && element.frame.maxY < app.frame.maxY - 70 { return }
            // Already scrolled past it (under the navigation bar): go back.
            if element.exists && element.frame.minY <= 140 { app.swipeDown(velocity: .slow) } else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable)
    }
}
