import XCTest

/// 2.10: when the local database cannot be opened the app shows an error page
/// instead of crashing. The failure is injected by a DEBUG-only launch flag.
final class StoreUnavailableUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testUnopenableStoreShowsErrorPageInsteadOfCrashing() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage210-store-unavailable-test"]
        app.launch()

        XCTAssertTrue(app.staticTexts["无法打开本机数据"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.buttons["homeHistoryButton"].exists)
    }
}
