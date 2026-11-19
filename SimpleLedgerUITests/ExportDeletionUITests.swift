import XCTest

/// Real native file saving, with a unique filename and UUID-isolated ledger.
/// Relaunches reuse only the test's store; no production data is selected.
final class ExportDeletionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testExportCancellationDefaultKeepAndDestructiveCancellationPreserveRecords() {
        let app = launchIsolatedApp()
        createExpense(app, description: "Stage26 取消删除保留", amount: "8.50")
        openLedger(app)
        openExportFromLedger(app)

        app.buttons["csvExport"].tap()
        let cancelExport = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancelExport.waitForExistence(timeout: 8))
        cancelExport.tap()
        XCTAssertTrue(app.staticTexts["csvExportResult"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["csvExportResult"].label, "已取消导出，账本和原文均保留。")
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        XCTAssertFalse(app.switches["csvFileSavedConfirmation"].exists)

        guard saveUniqueCSV(app) else { return }
        assertDefaultKeep(app, count: 1)
        prepareDeletion(app, count: 1)
        let cancelDeletion = app.buttons.matching(identifier: "csvCancelDeletion").firstMatch
        XCTAssertTrue(cancelDeletion.waitForExistence(timeout: 3))
        cancelDeletion.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        assertDefaultKeep(app, count: 1)
        capture(app, name: "Stage26 cancelled destructive confirmation resets file attestation")

        let keep = app.buttons["csvKeepTransactions"]
        reveal(keep, in: app)
        keep.tap()
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        back(app, title: "账本")
        assertSingleExpense(app, description: "Stage26 取消删除保留", amount: "8.50")

        app.terminate()
        app.launch()
        openLedger(app)
        assertSingleExpense(app, description: "Stage26 取消删除保留", amount: "8.50")
        openExportFromLedger(app)
        XCTAssertFalse(app.staticTexts["csvExportCount"].exists)
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        XCTAssertFalse(app.switches["csvFileSavedConfirmation"].exists)
    }

    @MainActor
    func testDoubleConfirmedDeletionRefreshesSummaryPreservesRawEntryAndSurvivesRestart() {
        let app = launchIsolatedApp()
        let memo = "Stage26 导出删除后仍保留的原始文字"
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 5))
        createExpense(app, description: "Stage26 确认删除人民币消费", amount: "8.50")
        openLedger(app)
        openSummary(app)
        assertSummary(app, expense: "8.50", count: 1)
        back(app, title: "账本")
        openExportFromLedger(app)
        guard saveUniqueCSV(app) else { return }
        assertDefaultKeep(app, count: 1)
        prepareDeletion(app, count: 1)
        capture(app, name: "Stage26 separate destructive confirmation with exact count")
        let confirm = app.buttons.matching(identifier: "csvConfirmDeletion").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertEqual(confirm.label, "确认删除 1 笔")
        confirm.tap()
        let result = app.staticTexts["csvDeletionResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(result.label, "已删除 1 笔已导出交易。原文、候选及其他交易均保留。")
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        XCTAssertFalse(app.buttons.matching(identifier: "csvConfirmDeletion").firstMatch.exists)
        capture(app, name: "Stage26 completed export deletion cannot repeat")
        back(app, title: "账本")
        XCTAssertTrue(app.staticTexts["暂无交易"].waitForExistence(timeout: 5))
        openSummary(app)
        assertSummary(app, expense: "0.00", count: 0)
        back(app, title: "账本")
        back(app, title: "简记")
        assertRawEntry(app, memo: memo)

        app.terminate()
        app.launch()
        openLedger(app)
        XCTAssertTrue(app.staticTexts["暂无交易"].waitForExistence(timeout: 5))
        openSummary(app)
        assertSummary(app, expense: "0.00", count: 0)
        back(app, title: "账本")
        openExportFromLedger(app)
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        XCTAssertFalse(app.staticTexts["csvExportCount"].exists)
        back(app, title: "账本")
        back(app, title: "简记")
        assertRawEntry(app, memo: memo)
    }

    @MainActor
    func testRestartBeforeFinalDestructiveConfirmationKeepsLedgerAndDropsAuthorization() {
        let app = launchIsolatedApp()
        createExpense(app, description: "Stage26 未确认最终删除", amount: "5.80")
        openLedger(app)
        openExportFromLedger(app)
        guard saveUniqueCSV(app) else { return }
        assertDefaultKeep(app, count: 1)
        prepareDeletion(app, count: 1)
        XCTAssertTrue(app.buttons.matching(identifier: "csvConfirmDeletion").firstMatch.exists)
        app.terminate()
        app.launch()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        openLedger(app)
        assertSingleExpense(app, description: "Stage26 未确认最终删除", amount: "5.80")
        openExportFromLedger(app)
        XCTAssertFalse(app.buttons["csvDeleteExported"].exists)
        XCTAssertFalse(app.switches["csvFileSavedConfirmation"].exists)
        XCTAssertFalse(app.staticTexts["csvExportCount"].exists)
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openLedger(_ app: XCUIApplication) {
        let ledger = app.navigationBars.buttons["账本"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5))
        ledger.tap()
        XCTAssertTrue(app.navigationBars["账本"].waitForExistence(timeout: 5))
        app.scrollToLedgerTransactions()
    }

    @MainActor
    private func openExportFromLedger(_ app: XCUIApplication) {
        app.buttons["ledgerCSVExport"].tap()
        XCTAssertTrue(app.navigationBars["导出 CSV"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func back(_ app: XCUIApplication, title: String) {
        // The CSV export is a sheet over the ledger: close it first.
        let close = app.buttons["csvClose"]
        if close.exists && close.isHittable {
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        // The summary is now part of the ledger page, so this may already be the target.
        if !(app.navigationBars[title].exists && !app.descendants(matching: .any)["transactionDetail"].exists) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        if title == "账本" { app.scrollToLedgerTransactions() }
    }

    @MainActor
    private func assertSingleExpense(_ app: XCUIApplication, description: String, amount: String) {
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains(description))
        XCTAssertTrue(rows.firstMatch.label.contains(amount))
        XCTAssertTrue(rows.firstMatch.label.contains("未指定账户"))
    }

    @MainActor
    private func assertDefaultKeep(_ app: XCUIApplication, count: Int) {
        let toggle = app.switches.matching(identifier: "csvFileSavedConfirmation").firstMatch
        reveal(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "0")
        let button = app.buttons["csvDeleteExported"]
        reveal(button, in: app)
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(app.staticTexts["csvDeletionCount"].label, "本次选中：\(count) 笔已导出交易")
    }

    @MainActor
    private func prepareDeletion(_ app: XCUIApplication, count: Int) {
        let toggle = app.switches.matching(identifier: "csvFileSavedConfirmation").firstMatch
        reveal(toggle, in: app)
        // SwiftUI exposes the labelled row as the switch frame. Tap its
        // trailing native control, as in the account/movement UI tests.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        let button = app.buttons["csvDeleteExported"]
        reveal(button, in: app)
        XCTAssertTrue(button.isEnabled)
        button.tap()
        let alert = app.alerts["删除本次导出的 \(count) 笔交易？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons.matching(identifier: "csvConfirmDeletion").firstMatch.exists)
    }

    @MainActor
    private func openSummary(_ app: XCUIApplication) {
        LedgerUITestSupport.openSummary(in: app)
    }

    @MainActor
    private func assertSummary(_ app: XCUIApplication, expense: String, count: Int) {
        for (id, value) in [("summaryExpense", "SGD \(expense)"), ("summaryExpenseCount", "\(count) 笔")] {
            let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
            reveal(element, in: app)
            XCTAssertEqual(element.value as? String, value)
        }
    }

    @MainActor
    private func assertRawEntry(_ app: XCUIApplication, memo: String) {
        app.tapHomeHistory()
        let rows = app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS %@", memo))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("未转录"))
        XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].buttons["未转录"].isSelected)
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            if element.exists, element.isHittable,
               element.frame.minY > app.navigationBars.firstMatch.frame.maxY,
               element.frame.maxY < app.frame.maxY - 20 { return }
            if element.exists && element.frame.minY < app.navigationBars.firstMatch.frame.maxY {
                app.swipeDown()
            } else { app.swipeUp() }
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }

    @MainActor
    private func createExpense(_ app: XCUIApplication, description: String, amount: String) {
        let manual = app.buttons["手动记账"]
        reveal(manual, in: app)
        manual.tap()
        let amountField = app.textFields["manualAmount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        amountField.tap()
        amountField.typeText(amount)
        app.buttons["完成"].tap()
        let descriptionField = app.textFields["manualDescription"]
        descriptionField.tap()
        descriptionField.typeText(description)
        app.buttons["完成"].tap()
        app.chooseManualPayment("未指定账户") // 3.0: 人民币支付 is not offered for new records
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func saveUniqueCSV(_ app: XCUIApplication) -> Bool {
        let export = app.buttons["csvExport"]
        reveal(export, in: app)
        export.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        let root = app.otherElements[
            "DOC.browsingRoot Source: com.apple.FileProvider.LocalStorage, Title: 我的iPhone"
        ].firstMatch
        guard root.waitForExistence(timeout: 3) else {
            XCTFail("原生导出未位于我的 iPhone，不保存到未知位置。")
            return false
        }
        let field = app.textFields["DOCPicker.filenameTextField"]
        // The document-provider root can appear before its filename form is ready.
        guard field.waitForExistence(timeout: 10), field.isHittable else {
            captureNativeExporter(app, name: "Stage29 native filename unavailable")
            XCTFail("找不到原生文件名输入框，不使用固定名称保存。")
            return false
        }
        let basename = "Stage26-\(UUID().uuidString)"
        field.tap()
        // Select through the native editing command: the picker can preselect the
        // filename without exposing a long-press "Select All" menu.
        field.typeKey("a", modifierFlags: .command)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        guard waitForValue("", in: field) else {
            captureNativeExporter(app, name: "Stage29 native filename not cleared")
            XCTFail("原生文件名没有完整清空，不继续输入或保存。")
            return false
        }
        field.typeText(basename)
        guard waitForValue(basename, in: field) else {
            captureNativeExporter(app, name: "Stage29 native filename not replaced")
            XCTFail("原生文件名没有完整替换为唯一名称，不执行保存。")
            return false
        }
        let proof = XCTAttachment(string: basename + ".csv")
        proof.name = "Stage26 unique exported CSV filename"
        proof.lifetime = .keepAlways
        add(proof)
        let save = app.buttons["DOCPicker.actionButton"]
        guard save.waitForExistence(timeout: 3), save.isEnabled, save.isHittable else {
            XCTFail("唯一文件名已填写，但系统保存按钮不可用。")
            return false
        }
        save.tap()
        let result = app.staticTexts["csvExportResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(result.label.contains("系统已完成导出"))
        XCTAssertFalse(app.staticTexts["csvExportError"].exists)
        return true
    }

    @MainActor
    private func waitForValue(_ value: String, in field: XCUIElement) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: field
        )
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    @MainActor
    private func captureNativeExporter(_ app: XCUIApplication, name: String) {
        capture(app, name: name)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + " hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
