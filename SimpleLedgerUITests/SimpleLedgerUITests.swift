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
    func testManualExpenseIncomeAndRepeatedTapSurviveRelaunch() {
        let app = launchApp()
        let suffix = UUID().uuidString.prefix(8)
        let expenseDescription = "Expense-\(suffix)"
        let incomeDescription = "Income-\(suffix)"

        openManualEntry(app)
        fillManualEntry(app, amount: "5.8", description: expenseDescription)
        app.buttons["manualSave"].doubleTap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["manualSaveSuccess"].exists)

        openManualEntry(app)
        app.segmentedControls["manualType"].buttons["个人收入"].tap()
        app.buttons["manualCategory"].tap()
        XCTAssertTrue(app.buttons["兼职收入"].waitForExistence(timeout: 3))
        app.buttons["兼职收入"].tap()
        fillManualEntry(app, amount: "12.50", description: incomeDescription)
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        let savedButton = app.buttons["已保存记录"]
        XCTAssertTrue(savedButton.waitForExistence(timeout: 5))
        if !savedButton.isHittable { app.swipeUp() }
        savedButton.tap()
        XCTAssertTrue(app.navigationBars["已保存记录"].waitForExistence(timeout: 5))
        let expenseRows = savedRows(app, containing: expenseDescription)
        let incomeRows = savedRows(app, containing: incomeDescription)
        XCTAssertTrue(expenseRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(expenseRows.count, 1)
        XCTAssertEqual(incomeRows.count, 1)
        XCTAssertTrue(expenseRows.firstMatch.label.contains("SGD 5.80"))
        XCTAssertTrue(expenseRows.firstMatch.label.contains("个人支出"))
        XCTAssertTrue(incomeRows.firstMatch.label.contains("SGD 12.50"))
        XCTAssertTrue(incomeRows.firstMatch.label.contains("兼职收入"))
        app.navigationBars.buttons["完成"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testManualValidationKeepsEnteredData() {
        let app = launchApp()
        openManualEntry(app)
        fillManualEntry(app, amount: "0", description: "Validation")
        app.buttons["manualSave"].tap()
        let error = app.alerts["无法保存"]
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.staticTexts["请输入大于 0 的 SGD 金额，最多保留两位小数。"].exists)
        error.buttons["知道了"].tap()
        let amount = app.textFields["manualAmount"]
        let description = app.textFields["manualDescription"]
        XCTAssertEqual(amount.value as? String, "0")
        XCTAssertEqual(description.value as? String, "Validation")
        app.navigationBars.buttons["取消"].tap()

        // A fresh form makes this independent of the simulator's caret position
        // when refocusing an existing text field.
        openManualEntry(app)
        app.textFields["manualAmount"].tap()
        app.textFields["manualAmount"].typeText("5.80")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.staticTexts["请填写交易描述。"].exists)
        error.buttons["知道了"].tap()
        XCTAssertEqual(amount.value as? String, "5.80")
        XCTAssertTrue(app.navigationBars["手动记账"].exists)
        app.navigationBars.buttons["取消"].tap()
    }

    @MainActor
    private func openManualEntry(_ app: XCUIApplication) {
        let button = app.buttons["手动记账"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        if !button.isHittable { app.swipeUp() }
        button.tap()
        XCTAssertTrue(app.navigationBars["手动记账"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func fillManualEntry(_ app: XCUIApplication, amount: String, description: String) {
        let amountField = app.textFields["manualAmount"]
        amountField.tap()
        amountField.typeText(amount)
        let descriptionField = app.textFields["manualDescription"]
        descriptionField.tap()
        descriptionField.typeText(description)
        // Optional merchant/location and notes deliberately stay blank.
    }

    @MainActor
    private func savedRows(_ app: XCUIApplication, containing description: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", description))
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
