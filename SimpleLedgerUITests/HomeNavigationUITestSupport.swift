import XCTest

extension XCUIApplication {
    /// The history entry is a small capsule right-aligned below the toolbar,
    /// not a toolbar icon. Dismiss the keyboard or scroll only when it is not already tappable.
    @MainActor
    func tapHomeHistory(file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons["homeHistoryButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        for _ in 0..<3 where !button.isHittable {
            let done = buttons["完成"]
            if keyboards.count > 0, done.exists, done.isHittable {
                done.tap()
            } else {
                scrollViews.firstMatch.swipeUp()
            }
        }
        XCTAssertTrue(button.isHittable, file: file, line: line)
        button.tap()
        XCTAssertTrue(navigationBars["历史记录"].waitForExistence(timeout: 5), file: file, line: line)
    }
}
