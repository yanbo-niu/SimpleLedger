import XCTest

/// 3.10「交通费提醒」设置：用隔离的账本和假通知中心，不碰真实设置。
final class Release310TransportReminderUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func openSettings(permission: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_SG"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE28_PERMISSION"] = permission
        app.launch()
        app.buttons["toolbar-settings"].tap()
        let toggle = app.switches["transportReminderToggle"]
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        // A tap while the list still glides only stops it.
        var frame = CGRect.zero
        for _ in 0..<10 where frame != toggle.frame {
            frame = toggle.frame
            Thread.sleep(forTimeInterval: 0.5)
        }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        // The settings page is longer since 界面 was added: this may be below the fold.
        let needsAccount = app.staticTexts["transportReminderNeedsAccount"]
        if !needsAccount.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(needsAccount.waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTurningOnAsksForAnAccountAndOffHidesTheRest() {
        let app = openSettings(permission: "allowed")
        XCTAssertFalse(app.staticTexts["transportReminderDenied"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["transportReminderTime"].exists)
        attach(app, "3.10 on without account")
        app.switches["transportReminderToggle"].coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["transportReminderNeedsAccount"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testDeniedPermissionIsExplained() {
        let app = openSettings(permission: "denied")
        XCTAssertTrue(app.staticTexts["transportReminderDenied"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["打开系统通知设置"].exists)
        attach(app, "3.10 denied")
    }
}
