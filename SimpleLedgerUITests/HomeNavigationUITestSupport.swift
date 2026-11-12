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
        // A tap right after launch can land while the startup view is swapped in.
        if !navigationBars["历史记录"].waitForExistence(timeout: 3), button.exists, button.isHittable {
            button.tap()
        }
        XCTAssertTrue(navigationBars["历史记录"].waitForExistence(timeout: 5), file: file, line: line)
    }

    /// Single-record AI transcription is a trailing swipe action on the card.
    @MainActor
    func swipeTranscribeFirst(file: StaticString = #filePath, line: UInt = #line) {
        let row = descendants(matching: .any).matching(identifier: "rawEntryHistoryRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), file: file, line: line)
        let button = buttons["rawEntryTranscribeSingle"].firstMatch
        for _ in 0..<3 where !button.exists {
            row.swipeLeft()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 3), file: file, line: line)
        button.tap()
    }
}
