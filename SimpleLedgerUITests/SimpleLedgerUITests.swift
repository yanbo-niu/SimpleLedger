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
            if title == "账本" {
                XCTAssertTrue(app.descendants(matching: .any)["ledgerList"].exists
                              || app.descendants(matching: .any)["ledgerEmptyState"].exists)
            } else {
                XCTAssertTrue(app.staticTexts["\(title)功能将在后续阶段开放。"].exists)
            }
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
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")
        formatter.dateFormat = "yyyy年M月d日"
        let todayHeader = app.staticTexts.matching(identifier: "ledgerDateHeader")
            .matching(NSPredicate(format: "label == %@", formatter.string(from: Date()))).firstMatch
        XCTAssertTrue(todayHeader.waitForExistence(timeout: 5))
        let expenseRows = savedRows(app, containing: expenseDescription)
        let incomeRows = savedRows(app, containing: incomeDescription)
        XCTAssertTrue(expenseRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(expenseRows.count, 1)
        XCTAssertEqual(incomeRows.count, 1)
        XCTAssertTrue(expenseRows.firstMatch.label.contains("-S$5.80"))
        XCTAssertTrue(expenseRows.firstMatch.label.contains("个人支出"))
        XCTAssertTrue(incomeRows.firstMatch.label.contains("+S$12.50"))
        XCTAssertTrue(incomeRows.firstMatch.label.contains("兼职收入"))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testLedgerEmptyStateUsesIsolatedStore() {
        let app = launchApp(extraArguments: ["-stage07-empty-ledger-test"])
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["还没有记账记录"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["添加第一笔交易后，就能在这里查看。"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "savedTransactionRow").count, 0)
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
    func testEditingAndConfirmedDeletionSurviveRelaunch() {
        let app = launchApp()
        let description = "Edit-\(UUID().uuidString.prefix(8))"
        openManualEntry(app)
        fillManualEntry(app, amount: "5.80", description: description)
        app.buttons["manualSave"].tap()
        openSavedRecords(app)
        let rows = savedRows(app, containing: description)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        rows.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["编辑记录"].waitForExistence(timeout: 3))
        let amount = app.textFields["manualAmount"]
        XCTAssertEqual(amount.value as? String, "5.80")
        amount.tap()
        // Explicitly target the trailing edge instead of assuming a center tap
        // puts the caret after every character in a right-aligned field.
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "8.50")
        XCTAssertEqual(amount.value as? String, "8.50")
        app.buttons["manualCategory"].tap()
        app.buttons["交通"].tap()
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["已保存记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.label.contains("-S$8.50"))
        XCTAssertTrue(rows.firstMatch.label.contains("交通"))
        XCTAssertEqual(rows.count, 1)

        rows.firstMatch.tap()
        app.segmentedControls["manualType"].buttons["个人收入"].tap()
        app.buttons["manualCategory"].tap()
        XCTAssertTrue(app.buttons["兼职收入"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["交通"].exists)
        app.buttons["兼职收入"].tap()
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["已保存记录"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openSavedRecords(app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("+S$8.50"))
        XCTAssertTrue(rows.firstMatch.label.contains("个人收入"))
        XCTAssertTrue(rows.firstMatch.label.contains("兼职收入"))

        rows.firstMatch.tap()
        let deleteButton = app.buttons["deleteTransaction"]
        if !deleteButton.isHittable { app.swipeUp() }
        deleteButton.tap()
        let confirmation = app.buttons["confirmDeleteTransaction"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        let cancelDeletion = app.buttons["cancelDeleteTransaction"].firstMatch
        if cancelDeletion.exists {
            cancelDeletion.tap()
        } else {
            // Native popover presentation omits the cancel action and provides
            // an outside dismissal region instead.
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        }
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["编辑记录"].exists)
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 3))
        rows.firstMatch.tap()
        if !deleteButton.isHittable { app.swipeUp() }
        deleteButton.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.tap()
        XCTAssertTrue(app.navigationBars["已保存记录"].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 0)
        app.terminate()
        app.launch()
        openSavedRecords(app)
        XCTAssertEqual(savedRows(app, containing: description).count, 0)
    }

    @MainActor
    private func openSavedRecords(_ app: XCUIApplication) {
        let button = app.buttons["已保存记录"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        if !button.isHittable { app.swipeUp() }
        button.tap()
        XCTAssertTrue(app.navigationBars["已保存记录"].waitForExistence(timeout: 5))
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
    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"] + extraArguments
        app.launch()
        return app
    }
}
