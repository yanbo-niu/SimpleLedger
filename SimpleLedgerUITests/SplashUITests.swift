import XCTest

/// 2.8: the splash covers the app at launch and a tap enters once loading is complete.
final class SplashUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSplashShowsAtLaunchAndTapEntersHomeOnceLoaded() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage07-empty-ledger-test"]
        app.launch()

        let splash = app.descendants(matching: .any)["splashScreen"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10))

        let loaded = NSPredicate(format: "value == %@", "已就绪")
        expectation(for: loaded, evaluatedWith: splash)
        waitForExpectations(timeout: 10)

        // Still covering the app: no tap yet, no automatic exit.
        XCTAssertTrue(splash.exists)
        splash.tap()

        XCTAssertTrue(app.buttons["homeHistoryButton"].waitForExistence(timeout: 3))
        XCTAssertFalse(splash.exists)
    }
}
