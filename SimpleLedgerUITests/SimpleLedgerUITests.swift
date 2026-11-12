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
    func testRawEntrySaveClearsInputAndAllowsNextEntry() {
        let app = launchApp()
        let input = app.descendants(matching: .any)["transactionInput"]
        let save = app.buttons["rawEntrySave"]
        let success = app.descendants(matching: .any)["rawEntrySaveSuccess"]
        let memo = "Stage10-\(UUID().uuidString)\n今天午饭5块8，原文保留。"
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.placeholderValue, "例如：今天中午吃蛋包饭花了5块8")
        XCTAssertEqual(save.label, "保存记录")
        XCTAssertFalse(save.isEnabled)

        // Two independent entries may contain identical text. The first double
        // tap must still create only one entry; history checks the exact total.
        for index in 0..<2 {
            input.tap()
            input.typeText(memo)
            XCTAssertTrue(success.waitForNonExistence(timeout: 3))
            app.buttons["完成"].tap()
            XCTAssertTrue(save.isEnabled)
            if index == 0 {
                save.doubleTap()
            } else {
                save.tap()
            }
            XCTAssertTrue(success.waitForExistence(timeout: 3))
            XCTAssertEqual(success.label, "原文已保存到本机，尚未入账。")
            let value = input.value as? String
            XCTAssertTrue(value == "" || value == input.placeholderValue)
            XCTAssertFalse(save.isEnabled)
            XCTAssertFalse(app.alerts["无法保存"].exists)
        }

        print("Stage10 UI persistence marker: \(memo)")
        openRawEntryHistory(app)
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        XCTAssertTrue(filter.buttons["未转录"].isSelected)
        let historyRows = rawEntryRows(app, containing: memo)
        XCTAssertTrue(historyRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(historyRows.count, 2)
        let originalLabels = historyRows.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(originalLabels.allSatisfy { $0.contains(memo) && $0.contains("未转录") })
        // Stage 22 exposes an explicit action; saving alone still leaves both
        // originals untranscribed and creates no pending or formal transaction.
        historyRows.firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["rawEntryTranscribeSingle"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["rawEntrySwipeDelete"].exists)
        historyRows.element(boundBy: 1).tap()
        filter.buttons["待确认"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: memo).count, 0)
        filter.buttons["未转录"].tap()
        XCTAssertEqual(historyRows.allElementsBoundByIndex.map(\.label), originalLabels)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertEqual(savedRows(app, containing: memo).count, 0)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openRawEntryHistory(app)
        XCTAssertEqual(historyRows.allElementsBoundByIndex.map(\.label), originalLabels)

        app.terminate()
        app.launch()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        openRawEntryHistory(app)
        XCTAssertTrue(filter.buttons["未转录"].isSelected)
        XCTAssertTrue(historyRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(historyRows.allElementsBoundByIndex.map(\.label), originalLabels)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertEqual(savedRows(app, containing: memo).count, 0)
    }

    @MainActor
    func testWhitespaceCannotBeSaved() {
        let app = launchApp(extraArguments: ["-stage07-empty-ledger-test"])
        let input = app.descendants(matching: .any)["transactionInput"]
        let save = app.buttons["rawEntrySave"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        input.tap()
        input.typeText(" ")
        app.buttons["完成"].tap()
        XCTAssertEqual(input.value as? String, " ")
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["rawEntrySaveSuccess"].exists)
    }

    @MainActor
    func testPlaceholderNavigationKeepsInput() {
        let app = launchApp()
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("交通 2.00")
        app.buttons["完成"].tap()

        XCTAssertFalse(app.navigationBars.buttons["历史记录"].exists)
        for title in ["历史记录", "账本", "账户", "设置"] {
            if title == "历史记录" {
                app.tapHomeHistory()
            } else {
                app.navigationBars.buttons[title].tap()
            }
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3))
            if title == "账本" {
                XCTAssertTrue(app.descendants(matching: .any)["ledgerList"].exists
                              || app.descendants(matching: .any)["ledgerEmptyState"].exists)
            } else if title == "历史记录" {
                XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].buttons["未转录"].isSelected)
            } else if title == "账户" {
                XCTAssertTrue(app.buttons["accountAdd"].exists)
            } else {
                XCTAssertTrue(app.buttons["openAISettingsSave"].exists)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(input.waitForExistence(timeout: 3))
            XCTAssertEqual(input.value as? String, "交通 2.00")
        }
    }

    @MainActor
    func testRawEntryHistoryEmptyTabsUseIsolatedStore() {
        let app = launchApp(extraArguments: ["-stage07-empty-ledger-test"])
        openRawEntryHistory(app)
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        XCTAssertTrue(filter.buttons["未转录"].isSelected)
        XCTAssertTrue(app.staticTexts["暂无未转录记录"].waitForExistence(timeout: 3))
        filter.buttons["待确认"].tap()
        XCTAssertTrue(filter.buttons["待确认"].isSelected)
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 3))
        filter.buttons["未转录"].tap()
        XCTAssertTrue(app.staticTexts["暂无未转录记录"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow").count, 0)
        XCTAssertFalse(app.buttons["AI 转录"].exists)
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
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 0)
        app.terminate()
        app.launch()
        openSavedRecords(app)
        XCTAssertEqual(savedRows(app, containing: description).count, 0)
    }

    @MainActor
    func testHomeLayoutCompactHistoryButtonAndFloatingManualEntry() {
        let app = launchApp(extraArguments: ["-stage11-history-test"])
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        for title in ["账本", "账户", "设置"] {
            XCTAssertTrue(app.navigationBars.buttons[title].exists)
        }
        XCTAssertFalse(app.navigationBars.buttons["历史记录"].exists)
        XCTAssertFalse(app.buttons["已保存记录"].exists)

        // A compact capsule right-aligned below the toolbar, above the input,
        // with the same count as the history page's "未转录" section.
        let history = app.buttons["homeHistoryButton"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertEqual(history.label, "历史记录")
        // The badge also counts entries in the "待确认" section, so only the
        // untranscribed part is pinned here.
        XCTAssertTrue((history.value as? String)?.hasPrefix("3 条待转录") == true)
        let save = app.buttons["rawEntrySave"]
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertLessThan(history.frame.maxY, input.frame.minY)
        XCTAssertGreaterThan(history.frame.minY, app.navigationBars["简记"].buttons["设置"].frame.maxY)
        XCTAssertLessThan(history.frame.width, save.frame.width / 2, "Compact, not a full-width bar.")
        // The count badge sticks out 6pt past the capsule's trailing edge.
        XCTAssertEqual(history.frame.maxX, save.frame.maxX, accuracy: 8, "Right-aligned with the content.")

        let manual = app.buttons["homeManualEntryButton"]
        XCTAssertTrue(manual.exists && manual.isHittable)
        XCTAssertEqual(manual.label, "手动记账")
        XCTAssertGreaterThan(manual.frame.midX, app.frame.midX)
        XCTAssertFalse(manual.frame.intersects(history.frame), "The floating button must not cover the history bar.")
        XCTAssertLessThanOrEqual(manual.frame.maxY, app.frame.maxY - 20, "Keep clear of the home indicator.")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Home layout compact history button and floating manual entry"
        shot.lifetime = .keepAlways
        add(shot)

        app.tapHomeHistory()
        XCTAssertEqual(app.staticTexts["rawEntryHistoryCount"].label, "共 3 条")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))

        manual.tap()
        XCTAssertTrue(app.navigationBars["手动记账"].waitForExistence(timeout: 3))
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testRawEntryBatchSelectionBothTabsAndLedgerIsolation() {
        let app = launchApp(extraArguments: ["-stage11-history-test"])
        openRawEntryHistory(app)
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        let delete = app.buttons["rawEntryDelete"]
        let count = app.staticTexts["rawEntrySelectionCount"]
        let total = app.staticTexts["rawEntryHistoryCount"]
        XCTAssertEqual(total.label, "共 3 条")
        app.buttons["rawEntrySelect"].tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条")
        XCTAssertFalse(delete.isEnabled)
        rawEntryRows(app, containing: "Stage11 未转录 A").firstMatch.tap()
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        XCTAssertEqual(count.label, "已选 2 / 共 3 条")
        rawEntryRows(app, containing: "Stage11 未转录 A").firstMatch.tap()
        XCTAssertEqual(count.label, "已选 1 / 共 3 条")
        app.buttons["rawEntryCancelSelection"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 未转录").count, 3)

        app.buttons["rawEntrySelect"].tap()
        rawEntryRows(app, containing: "Stage11 未转录 A").firstMatch.tap()
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        delete.tap()
        let confirmation = app.alerts["删除所选记录？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        XCTAssertTrue(confirmation.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "2 条原始记录")).firstMatch.exists)
        confirmation.buttons["取消"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 未转录").count, 3)
        XCTAssertEqual(count.label, "已选 2 / 共 3 条")

        filter.buttons["待确认"].tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条")
        XCTAssertFalse(delete.isEnabled)
        rawEntryRows(app, containing: "Stage11 已转录 A").firstMatch.tap()
        rawEntryRows(app, containing: "Stage11 已转录 B").firstMatch.tap()
        XCTAssertEqual(count.label, "已选 2 / 共 3 条")
        delete.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        XCTAssertTrue(confirmation.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "不会删除已生成的账本交易")).firstMatch.exists)
        confirmation.buttons["删除 2 条记录"].firstMatch.tap()
        XCTAssertTrue(app.buttons["rawEntrySelect"].waitForExistence(timeout: 3))
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 已转录").count, 1)
        XCTAssertTrue(rawEntryRows(app, containing: "Stage11 已转录 C").firstMatch.exists)
        XCTAssertEqual(total.label, "共 1 条")

        // Deleting the final selected original produces the normal empty state.
        app.buttons["rawEntrySelect"].tap()
        rawEntryRows(app, containing: "Stage11 已转录 C").firstMatch.tap()
        confirmRawEntryDeletion(app, count: 1)
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 3))
        XCTAssertEqual(total.label, "共 0 条")
        filter.buttons["未转录"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 未转录").count, 3)
        app.buttons["rawEntrySelect"].tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条")
        rawEntryRows(app, containing: "Stage11 未转录 A").firstMatch.tap()
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        confirmRawEntryDeletion(app, count: 2)
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 未转录").count, 1)
        XCTAssertTrue(rawEntryRows(app, containing: "Stage11 未转录 C").firstMatch.exists)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        let expense = savedRows(app, containing: "Stage11 正式支出").firstMatch
        let income = savedRows(app, containing: "Stage11 正式收入").firstMatch
        XCTAssertTrue(expense.waitForExistence(timeout: 3))
        XCTAssertTrue(expense.label.contains("-S$5.80"))
        XCTAssertTrue(income.label.contains("+S$12.50"))
        XCTAssertEqual(savedRows(app, containing: "Stage11 正式").count, 2)
    }

    @MainActor
    func testRawEntrySelectAllTogglesSyncsAndClearsPerSegment() {
        let app = launchApp(extraArguments: ["-stage11-history-test"])
        openRawEntryHistory(app)
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        let count = app.staticTexts["rawEntrySelectionCount"]
        let toggle = app.buttons["selectAllToggle"]
        XCTAssertFalse(toggle.exists, "全选只在选择模式下出现")
        app.buttons["rawEntrySelect"].tap()
        XCTAssertEqual(toggle.label, "全选")
        toggle.tap()
        XCTAssertEqual(count.label, "已选 3 / 共 3 条")
        XCTAssertEqual(toggle.label, "取消全选")
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        XCTAssertEqual(count.label, "已选 2 / 共 3 条")
        XCTAssertEqual(toggle.label, "全选")
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        XCTAssertEqual(toggle.label, "取消全选", "手动勾满后自动变为取消全选")
        toggle.tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条")
        XCTAssertEqual(toggle.label, "全选")

        toggle.tap()
        filter.buttons["待确认"].tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条", "切换分段清空已选，且只计当前分段")
        toggle.tap()
        app.buttons["rawEntryDelete"].tap()
        let confirmation = app.alerts["删除所选记录？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        XCTAssertTrue(confirmation.buttons["删除 3 条记录"].exists, "全选后批量删除保留二次确认")
        confirmation.buttons["取消"].tap()
        app.buttons["rawEntryCancelSelection"].tap()
        XCTAssertFalse(toggle.exists)
        app.buttons["rawEntrySelect"].tap()
        XCTAssertEqual(count.label, "已选 0 / 共 3 条", "退出选择模式后重新进入不保留已选")
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 已转录").count, 3)
    }

    @MainActor
    func testRawEntryDeletionFailureKeepsVisibleRecords() {
        let app = launchApp(extraArguments: ["-stage11-history-test", "-stage11-delete-failure-test"])
        openRawEntryHistory(app)
        app.buttons["rawEntrySelect"].tap()
        rawEntryRows(app, containing: "Stage11 未转录 A").firstMatch.tap()
        rawEntryRows(app, containing: "Stage11 未转录 B").firstMatch.tap()
        confirmRawEntryDeletion(app, count: 2)
        let error = app.alerts["无法删除记录"]
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "删除失败")).firstMatch.exists)
        error.buttons["知道了"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 未转录").count, 3)
        XCTAssertEqual(app.staticTexts["rawEntrySelectionCount"].label, "已选 2 / 共 3 条")
        XCTAssertTrue(app.buttons["rawEntryCancelSelection"].exists)
        app.buttons["rawEntryCancelSelection"].tap()
        app.segmentedControls["rawEntryHistoryFilter"].buttons["待确认"].tap()
        XCTAssertEqual(rawEntryRows(app, containing: "Stage11 已转录").count, 3)
    }

    @MainActor
    func testRawEntrySelectedDeletionSurvivesRelaunch() {
        let app = launchApp()
        let marker = "S11-\(UUID().uuidString.prefix(8))"
        let deletedText = "\(marker)-delete"
        let keptText = "\(marker)-keep"
        let input = app.descendants(matching: .any)["transactionInput"]
        for text in [deletedText, keptText] {
            XCTAssertTrue(input.waitForExistence(timeout: 3))
            input.tap()
            input.typeText(text)
            app.buttons["完成"].tap()
            app.buttons["rawEntrySave"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
        }
        openRawEntryHistory(app)
        let keptLabel = rawEntryRows(app, containing: keptText).firstMatch.label
        app.buttons["rawEntrySelect"].tap()
        rawEntryRows(app, containing: deletedText).firstMatch.tap()
        confirmRawEntryDeletion(app, count: 1)
        XCTAssertTrue(rawEntryRows(app, containing: deletedText).firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertEqual(rawEntryRows(app, containing: keptText).firstMatch.label, keptLabel)
        // Selection itself must not survive an application restart.
        app.buttons["rawEntrySelect"].tap()
        rawEntryRows(app, containing: keptText).firstMatch.tap()
        app.terminate()
        app.launch()
        openRawEntryHistory(app)
        XCTAssertEqual(rawEntryRows(app, containing: deletedText).count, 0)
        XCTAssertEqual(rawEntryRows(app, containing: keptText).firstMatch.label, keptLabel)
        XCTAssertTrue(app.buttons["rawEntrySelect"].exists)
        XCTAssertFalse(app.buttons["rawEntryDelete"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        XCTAssertEqual(savedRows(app, containing: marker).count, 0)
    }

    @MainActor
    private func confirmRawEntryDeletion(_ app: XCUIApplication, count: Int) {
        app.buttons["rawEntryDelete"].tap()
        let confirmation = app.alerts["删除所选记录？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["删除 \(count) 条记录"].firstMatch.tap()
    }

    @MainActor
    private func openRawEntryHistory(_ app: XCUIApplication) {
        app.tapHomeHistory()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func rawEntryRows(_ app: XCUIApplication, containing text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS %@", text))
    }

    @MainActor
    private func openSavedRecords(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["已保存记录"].exists, "The duplicate home ledger shortcut was removed.")
        let button = app.navigationBars.buttons["账本"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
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
        // Every disk regression owns a unique store, retained only for that
        // test's process relaunches. Never run schema experiments in user data.
        if !extraArguments.contains("-stage07-empty-ledger-test")
            && !extraArguments.contains("-stage11-history-test") {
            app.launchArguments.append("-stage14-account-test")
            app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        }
        app.launch()
        return app
    }
}
