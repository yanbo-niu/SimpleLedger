import XCTest

/// Each test creates its own UUID disk store and uses the real system exporter.
/// The save test requires a verified unique filename before touching Save.
final class CSVExportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testEmptyRangeUsesNativeExporterAndCancellationPreservesLedger() {
        let app = launchIsolatedApp()
        openExport(app)
        XCTAssertTrue(app.datePickers["csvStartDate"].exists)
        XCTAssertTrue(app.datePickers["csvEndDate"].exists)
        XCTAssertFalse(app.staticTexts["csvExportCount"].exists)
        exportAndCancel(app)
        XCTAssertEqual(app.staticTexts["csvExportCount"].label, "本次文件：0 笔正式交易")
        XCTAssertTrue(app.staticTexts["csvEmptyRange"].exists)
        XCTAssertEqual(app.staticTexts["csvExportResult"].label, "已取消导出，账本和原文均保留。")
        XCTAssertFalse(app.staticTexts["csvExportError"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["还没有记账记录"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testApprovedRMBExportUsesFreshSnapshotAndKeepsTransactionsAfterRelaunch() {
        let app = launchIsolatedApp()
        createExpense(app, description: "Stage25 CSV 已批准人民币消费", amount: "8.50")
        openExport(app)
        exportAndCancel(app)
        XCTAssertEqual(app.staticTexts["csvExportCount"].label, "本次文件：1 笔正式交易")
        XCTAssertFalse(app.staticTexts["csvEmptyRange"].exists)
        XCTAssertFalse(app.staticTexts["csvExportError"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage25 CSV export range and retained approved record"
        shot.lifetime = .keepAlways
        add(shot)

        app.terminate()
        app.launch()
        app.navigationBars.buttons["账本"].tap()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("8.50"))
        XCTAssertTrue(rows.firstMatch.label.contains("人民币支付"))
        app.buttons["ledgerCSVExport"].tap()
        XCTAssertFalse(app.staticTexts["csvExportCount"].exists)
        exportAndCancel(app)
        XCTAssertEqual(app.staticTexts["csvExportCount"].label, "本次文件：1 笔正式交易")
    }

    @MainActor
    func testNativeSaveCreatesUniqueCSVAndPreservesApprovedLedger() {
        let app = launchIsolatedApp()
        createExpense(app, description: "Stage25 原生文件保存人民币消费", amount: "8.50")
        openExport(app)
        app.buttons["csvExport"].tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        attachHierarchy(app, name: "Stage25 native save initial hierarchy")

        // The verified simulator picker opens at the local On My iPhone root.
        // Do not accept a cloud/unknown destination just to complete the test.
        let localRoot = app.otherElements[
            "DOC.browsingRoot Source: com.apple.FileProvider.LocalStorage, Title: 我的iPhone"
        ].firstMatch
        guard localRoot.waitForExistence(timeout: 3) else {
            XCTFail("原生导出未位于我的 iPhone；保留现场，不保存到未知位置。")
            return
        }

        let editableField = app.textFields["DOCPicker.filenameTextField"]
        guard editableField.waitForExistence(timeout: 3) else {
            attachHierarchy(app, name: "Stage25 native filename field missing")
            XCTFail("未找到原生文件名输入框；不以固定文件名保存。")
            return
        }
        // The native filename field edits the basename; its hidden extension
        // is supplied by the CSV content type.
        let uniqueBasename = "Stage25-\(UUID().uuidString)"
        let uniqueFilename = uniqueBasename + ".csv"
        editableField.tap()
        let originalName = editableField.value as? String ?? ""
        editableField.press(forDuration: 1.0)
        let selectAll = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"])).firstMatch
        if selectAll.waitForExistence(timeout: 2) { selectAll.tap() }
        editableField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: originalName.count) + uniqueBasename)
        guard editableField.value as? String == uniqueBasename else {
            attachHierarchy(app, name: "Stage25 native filename verification failed")
            XCTFail("文件名未完整替换为唯一名称；不保存。")
            return
        }
        attachHierarchy(app, name: "Stage25 native unique filename verified")
        let filenameProof = XCTAttachment(string: uniqueFilename)
        filenameProof.name = "Stage25 saved unique CSV filename"
        filenameProof.lifetime = .keepAlways
        add(filenameProof)

        let save = app.buttons["DOCPicker.actionButton"]
        guard save.waitForExistence(timeout: 3), save.isEnabled, save.isHittable else {
            XCTFail("唯一文件名已填写，但系统保存按钮不可用。")
            return
        }
        save.tap()
        let result = app.staticTexts["csvExportResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(result.label, "系统已完成导出，请到所选位置核对文件。账本和原文均保留。")
        XCTAssertFalse(app.staticTexts["csvExportError"].exists)
        XCTAssertEqual(app.staticTexts["csvExportCount"].label, "本次文件：1 笔正式交易")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage25 successful native file export"
        shot.lifetime = .keepAlways
        add(shot)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("8.50"))
        XCTAssertTrue(rows.firstMatch.label.contains("人民币支付"))
    }

    @MainActor
    private func attachHierarchy(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openExport(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.buttons["账本"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["账本"].tap()
        XCTAssertTrue(app.buttons["ledgerCSVExport"].waitForExistence(timeout: 5))
        app.buttons["ledgerCSVExport"].tap()
        XCTAssertTrue(app.navigationBars["导出 CSV"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func exportAndCancel(_ app: XCUIApplication) {
        app.buttons["csvExport"].tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage25 native CSV file exporter"
        shot.lifetime = .keepAlways
        add(shot)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["csvExportResult"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["csvExportResult"].label, "已取消导出，账本和原文均保留。")
    }

    @MainActor
    private func createExpense(_ app: XCUIApplication, description: String, amount: String) {
        let manual = app.buttons["手动记账"]
        if !manual.isHittable { app.swipeUp() }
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
        let payment = app.buttons["manualAccount"]
        if !payment.isHittable { app.swipeUp() }
        payment.tap()
        app.buttons["人民币支付"].firstMatch.tap()
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
    }
}
