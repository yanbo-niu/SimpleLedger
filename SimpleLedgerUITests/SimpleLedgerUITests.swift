//
//  SimpleLedgerUITests.swift
//  SimpleLedgerUITests
//
//  Created by Niu Yanbo on 1/11/26.
//

import XCTest

final class SimpleLedgerUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSubmissionShowsNoticeAndKeepsInput() {
        let app = launchApp()
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.placeholderValue, "例如：今天中午吃蛋包饭花了5块8")

        input.tap()
        input.typeText("今天午饭 5.80")
        app.buttons["完成"].tap()
        app.buttons["记一笔"].tap()

        let notice = app.alerts["记账功能尚未开放"]
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertTrue(notice.staticTexts["交易处理将在后续阶段加入，本次输入尚未保存。"].exists)
        notice.buttons["知道了"].tap()
        XCTAssertEqual(input.value as? String, "今天午饭 5.80")
    }

    @MainActor
    func testPlaceholderNavigationKeepsInput() {
        let app = launchApp()
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("交通 2.00")
        app.buttons["完成"].tap()

        for title in ["账本", "账户", "设置"] {
            app.navigationBars.buttons[title].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3))
            XCTAssertTrue(app.staticTexts["\(title)功能将在后续阶段开放。"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(input.waitForExistence(timeout: 3))
            XCTAssertEqual(input.value as? String, "交通 2.00")
        }
    }

    @MainActor
    private func launchApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"]
        app.launch()
        return app
    }
}
