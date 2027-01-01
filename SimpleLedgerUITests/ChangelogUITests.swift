import XCTest

final class ChangelogUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSettingsShowsVersionAndChangelogNewestFirst() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage07-empty-ledger-test", "-stage20-settings-test"]
        app.launchEnvironment["STAGE20_SETTINGS_ID"] = UUID().uuidString
        app.launch()

        let settings = app.navigationBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))

        let link = app.buttons["changelogLink"]
        for _ in 0..<6 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        let version = app.descendants(matching: .any).matching(identifier: "appVersion").firstMatch
        XCTAssertTrue(version.exists)
        let shown = version.label + " " + String(describing: version.value ?? "")
        XCTAssertTrue(shown.contains("3.15"), shown)

        link.tap()
        XCTAssertTrue(app.navigationBars["更新日志"].waitForExistence(timeout: 5))
        let newest = app.descendants(matching: .any)["changelogVersion-3.15"]
        XCTAssertTrue(newest.waitForExistence(timeout: 3))
        let newestTop = newest.frame.minY
        let older = app.descendants(matching: .any)["changelogVersion-2.0"]
        for _ in 0..<16 where !older.exists { app.swipeUp() }
        XCTAssertTrue(older.exists)
        XCTAssertLessThan(newestTop, older.frame.minY)

        for _ in 0..<15 where !app.descendants(matching: .any)["changelogVersion-1.0"].exists { app.swipeUp() }
        XCTAssertTrue(app.descendants(matching: .any)["changelogVersion-1.0"].exists)
    }
}
