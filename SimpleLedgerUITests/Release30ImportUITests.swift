import XCTest

/// 3.0 stage 6: the import page (designs 19–23). The system file picker
/// cannot be driven, so `-stage30-import-test` hands the page a file.
final class Release30ImportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private let headers = ["日期", "类型", "资金往来用途", "分类", "内容", "实际个人收支", "币种", "所在地", "支付方式",
                           "账户1", "账户1币种", "账户1变化", "账户2", "账户2币种", "账户2变化", "实际扣款", "实际扣款币种",
                           "待补充状态", "从账户", "从金额", "从币种", "到账户", "到金额", "到币种", "商家/地点", "备注",
                           "结清状态", "记录时间", "最后修改时间"]

    private func csv(_ rows: [[String: String]]) -> String {
        func cell(_ value: String) -> String { "\"" + value + "\"" }
        var text = "\u{FEFF}" + headers.map(cell).joined(separator: ",") + "\r\n"
        for row in rows { text += headers.map { cell(row[$0] ?? "") }.joined(separator: ",") + "\r\n" }
        return Data(text.utf8).base64EncodedString()
    }

    @MainActor
    private func launch(file: String, name: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage30-import-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE30_IMPORT_CSV"] = file
        app.launchEnvironment["STAGE30_IMPORT_NAME"] = name
        app.launch()
        app.navigationBars.buttons["设置"].tap()
        let link = app.buttons["settingsImportCSV"]
        for _ in 0..<4 where !(link.exists && link.isHittable) { app.swipeUp() }
        link.tap()
        XCTAssertTrue(app.navigationBars["导入"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    func testConfirmedFileIsImportedAsHistoryAndShowsInTheLedger() {
        let today = Self.today()
        let app = launch(file: csv([
            ["日期": today, "类型": "支出", "分类": "正餐", "内容": "拉面", "实际个人收支": "-1480.00", "币种": "JPY", "所在地": "日本"],
            ["日期": today, "类型": "收入", "分类": "其他收入", "内容": "红包", "实际个人收支": "50.00", "币种": "SGD", "所在地": "新加坡"],
        ]), name: "简记导出.csv")
        // Initial: the AI prompt card with 复制; no confirm yet.
        XCTAssertTrue(app.buttons["importCopyPrompt"].exists)
        XCTAssertFalse(app.buttons["importConfirm"].exists)
        app.buttons["importChooseFile"].tap()

        let count = app.descendants(matching: .any)["importRowCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue(count.label.contains("2 条"), count.label)
        XCTAssertEqual(app.descendants(matching: .any)["importExpense-JPY"].value as? String, "JPY 1,480.00")
        XCTAssertEqual(app.descendants(matching: .any)["importIncome-SGD"].value as? String, "SGD 50.00")
        XCTAssertFalse(app.buttons["importCopyPrompt"].exists, "The prompt is hidden while confirming.")
        let confirm = app.buttons["importConfirm"]
        for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
        XCTAssertEqual(confirm.label, "确认导入 2 条")
        confirm.tap()

        XCTAssertTrue(app.staticTexts["importDone"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["importDone"].label, "已导入 2 条记录")
        app.buttons["importFinish"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons["账本"].tap()
        let jpy = app.descendants(matching: .any)["summaryExpense-JPY"]
        XCTAssertTrue(jpy.waitForExistence(timeout: 5))
        XCTAssertEqual(jpy.value as? String, "JPY 1,480.00")
    }

    /// 3.6: the same file again is all duplicates; the first import can be undone.
    @MainActor
    func testASecondImportSkipsWhatIsThereAndAnImportCanBeUndone() {
        let app = launch(file: csv([
            ["日期": "2026-03-02", "类型": "支出", "分类": "正餐", "内容": "拉面", "实际个人收支": "-12.00", "币种": "SGD"],
            ["日期": "2026-03-03", "类型": "支出", "分类": "正餐", "内容": "鸡饭", "实际个人收支": "-5.00", "币种": "SGD"],
        ]), name: "三月.csv")
        app.buttons["importChooseFile"].tap()
        let confirm = app.buttons["importConfirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["importSkipDuplicates"].exists)
        for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        XCTAssertTrue(app.staticTexts["importDone"].waitForExistence(timeout: 5))
        app.buttons["importFinish"].tap()

        app.buttons["settingsImportCSV"].tap()
        let undo = app.buttons["importBatchUndo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        add(XCTAttachment(screenshot: app.screenshot()))
        app.buttons["importChooseFile"].tap()
        let skip = app.switches["importSkipDuplicates"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        XCTAssertTrue(skip.label.contains("跳过账本里已有的 2 条"), skip.label)
        add(XCTAttachment(screenshot: app.screenshot()))
        for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
        XCTAssertFalse(confirm.isEnabled)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["settingsImportCSV"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        let alert = app.alerts["撤销这次导入？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["取消"].tap()
        XCTAssertTrue(undo.exists)
        undo.tap()
        alert.buttons["删除 2 条记录"].tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testABrokenFileIsRefusedWithLineReasonsAndNoConfirmButton() {
        let app = launch(file: csv([
            ["日期": "2026/3/2", "类型": "支出", "分类": "正餐", "内容": "午饭", "实际个人收支": "-5.00", "币种": "SGD"],
            ["日期": "2026-03-02", "类型": "支出", "分类": "正餐", "内容": "午饭", "实际个人收支": "-5.00", "币种": "USD"],
        ]), name: "旧版.csv")
        app.buttons["importChooseFile"].tap()
        let failed = app.descendants(matching: .any)["importFailed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 5))
        XCTAssertTrue(failed.label.contains("整个文件没有导入"), failed.label)
        let issues = app.descendants(matching: .any).matching(identifier: "importIssue")
        XCTAssertEqual(issues.count, 2)
        XCTAssertTrue(issues.element(boundBy: 0).label.contains("第 2 行"), issues.element(boundBy: 0).label)
        XCTAssertTrue(issues.element(boundBy: 1).label.contains("USD"), issues.element(boundBy: 1).label)
        XCTAssertFalse(app.buttons["importConfirm"].exists)
        XCTAssertTrue(app.buttons["importChooseAgain"].exists)
    }

    private static func today() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: .now)
    }
}
