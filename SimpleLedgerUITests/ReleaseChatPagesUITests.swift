import XCTest

/// Beta 版其余页面的新样子：账本、搜索、详情、外币往来、账户、记账、兑换／转账。
/// 只用示例数据，每次都是新的独立存储。
final class ReleaseChatPagesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(tab: String? = nil, english: Bool = false, dark: Bool = true, largest: Bool = false,
                        extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage-demo-recording", "-stage-no-timecode",
                               "-stage-beta-interface", "-stage-chat-no-motion"]
            + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"]
                       : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"])
            + (largest ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []) + extra
        app.launchEnvironment = environment
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        if let tab {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 15))
            app.tabBars.buttons[tab].tap()
        }
        return app
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.appearance = .light }
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    func testLedgerCategorySearchAndDetail() {
        let app = launch(tab: "账本")
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        attach(app, "ledger today")
        app.buttons["range-month"].tap()
        XCTAssertTrue(app.buttons["range-month"].isSelected)
        XCTAssertTrue(any("summaryIncome-SGD", app).waitForExistence(timeout: 5))
        attach(app, "ledger month")
        let meal = app.buttons["summaryExpenseCategory-meal"].firstMatch
        let category = meal.exists ? meal : app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'summaryExpenseCategory-'")).firstMatch
        reveal(category, app)
        category.tap()
        XCTAssertTrue(any("categoryDetailTotal", app).waitForExistence(timeout: 5))
        attach(app, "category")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["ledgerSearch"].waitForExistence(timeout: 5))
        app.buttons["ledgerSearch"].tap()
        let field = app.textFields["ledgerSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("bus")
        XCTAssertEqual(app.staticTexts["ledgerSearchCount"].label, "找到 2 笔，全部日期")
        attach(app, "search")
        app.descendants(matching: .any).matching(identifier: "savedTransactionRow").firstMatch.tap()
        XCTAssertTrue(any("transactionDetailTitle", app).waitForExistence(timeout: 5))
        attach(app, "detail")
        app.buttons["transactionDetailEdit"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        attach(app, "edit")
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["ledgerSearchCancel"].waitForExistence(timeout: 5))
        app.buttons["ledgerSearchCancel"].tap()
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testSelectingInTheLedgerStillAsksBeforeDeleting() {
        let app = launch(tab: "账本")
        XCTAssertTrue(app.buttons["ledgerMore"].waitForExistence(timeout: 10))
        app.buttons["ledgerMore"].tap()
        app.buttons["ledgerSelect"].tap()
        let row = any("savedTransactionRow", app)
        reveal(row, app)
        row.tap()
        attach(app, "ledger selecting")
        app.buttons["ledgerDeleteSelected"].tap()
        XCTAssertTrue(app.buttons["保留全部"].waitForExistence(timeout: 5))
        attach(app, "ledger delete asked")
        app.buttons["保留全部"].tap()
        app.buttons["ledgerCancelSelection"].tap()
        XCTAssertTrue(row.exists)
    }

    @MainActor
    func testForeignEntryIsAskedInTheChatAndListed() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        let amount = app.textFields["manualAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        attach(app, "entry empty")
        amount.tap()
        amount.typeText("45")
        app.buttons["manualCurrency"].tap()
        app.buttons["人民币 CNY"].tap()
        let name = any("manualDescription", app)
        name.tap()
        name.typeText("Book")
        app.buttons["keyboardDone"].tap()
        let card = app.buttons["DBS Debit · 银行卡"]
        reveal(card, app)
        card.tap()
        XCTAssertTrue(card.isSelected)
        attach(app, "entry chips")
        app.swipeDown()
        XCTAssertTrue(any("manualActualCharge", app).waitForExistence(timeout: 5))
        attach(app, "entry foreign")
        app.buttons["manualSave"].tap()
        let later = app.buttons["还不知道"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        attach(app, "charge asked")
        later.tap()
        app.tabBars.buttons["账本"].tap()
        // 3.14: a purchase is no exchange. It waits in the ledger, one tap from its charge.
        XCTAssertTrue(any("foreignEntry", app).waitForExistence(timeout: 5))
        attach(app, "ledger foreign")
        any("foreignEntry", app).tap()
        XCTAssertTrue(app.staticTexts["foreignEmpty"].waitForExistence(timeout: 5))
        attach(app, "foreign")
        app.navigationBars.buttons.firstMatch.tap()
        any("awaitingEntry", app).tap()
        let waiting = any("awaitingRow", app)
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        attach(app, "awaiting")
        waiting.tap()
        let charge = any("manualActualCharge", app)
        XCTAssertTrue(charge.waitForExistence(timeout: 5))
        attach(app, "awaiting editor")
        charge.tap()
        charge.typeText("5.5")
        app.buttons["keyboardDone"].tap()
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.staticTexts["awaitingEmpty"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(any("foreignEntry", app).waitForExistence(timeout: 5))
        XCTAssertFalse(any("awaitingEntry", app).exists)
    }

    @MainActor
    func testTransferSaysWhatHappens() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        XCTAssertTrue(app.buttons["manualType-exchange"].waitForExistence(timeout: 5))
        app.buttons["manualType-exchange"].tap()
        app.buttons["transferFromAccount"].tap()
        app.buttons["DBS Debit"].tap()
        app.buttons["transferToAccount"].tap()
        app.buttons["Cash"].tap()
        app.textFields["transferFromAmount"].tap()
        app.textFields["transferFromAmount"].typeText("100")
        app.buttons["keyboardDone"].tap()
        XCTAssertTrue(app.staticTexts["transferSummary"].label.contains("DBS Debit 减少 SGD 100.00，Cash 增加 SGD 100.00"))
        attach(app, "transfer")
        app.buttons["transferDate"].tap()
        XCTAssertTrue(any("transferDateCalendar", app).waitForExistence(timeout: 5))
        attach(app, "transfer date")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(any("chatPosted", app).waitForExistence(timeout: 5))
        attach(app, "transfer posted")
    }

    @MainActor
    func testAccountsKeepTheSwipeAndTheSync() {
        let app = launch(tab: "账户")
        let line = any("accountCurrentTotal-SGD", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        attach(app, "accounts")
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'accountLine-'")).firstMatch.swipeLeft()
        let adjust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'accountAdjust-'")).firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 5))
        attach(app, "accounts swipe")
        adjust.tap()
        let actual = app.textFields["adjustActualBalance"]
        XCTAssertTrue(actual.waitForExistence(timeout: 5))
        actual.tap()
        actual.typeText("100")
        attach(app, "adjust")
        app.buttons["adjustCancel"].tap()
        app.buttons["accountSyncBalances"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].tap()
        app.buttons["accountAdd"].tap()
        XCTAssertTrue(app.buttons["取消"].firstMatch.waitForExistence(timeout: 5))
        attach(app, "new account")
    }

    @MainActor
    func testSettingsAndAIService() {
        let app = launch(tab: "设置", extra: ["-stage20-settings-test"],
                         environment: ["STAGE20_SETTINGS_ID": UUID().uuidString])
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 10))
        attach(app, "settings")
        reveal(app.buttons["aiProviderLink"], app)
        app.buttons["aiProviderLink"].tap()
        XCTAssertTrue(app.buttons["aiProvider-custom"].waitForExistence(timeout: 5))
        app.buttons["aiProvider-custom"].tap()
        XCTAssertTrue(app.buttons["aiProvider-custom"].isSelected)
        attach(app, "ai")
        app.buttons["openAISettingsSave"].tap()
        let message = any("openAISettingsMessage", app)
        reveal(message, app)
        attach(app, "ai end")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 5))
        app.swipeUp()
        attach(app, "settings middle")
        reveal(app.buttons["changelogLink"], app)
        attach(app, "settings end")
        app.buttons["changelogLink"].tap()
        XCTAssertTrue(any("changelogVersion-3.11", app).waitForExistence(timeout: 5))
        attach(app, "changelog")
    }

    @MainActor
    func testReminderAndYesterday() {
        let app = launch(tab: "设置", extra: ["-stage28-notification-test"],
                         environment: ["STAGE28_NOTIFICATION_ID": UUID().uuidString, "STAGE28_PERMISSION": "allowed"])
        let link = app.buttons["dailyNotificationSettingsLink"]
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 10))
        reveal(link, app)
        link.tap()
        XCTAssertTrue(any("dailyNotificationEnabled", app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["dailyNotificationSaveTime"].exists, "Only after the time was changed.")
        attach(app, "reminder")
        app.buttons["dailyReportLink"].tap()
        XCTAssertTrue(any("dailyReportStatus", app).waitForExistence(timeout: 5))
        attach(app, "yesterday")
    }

    @MainActor
    func testBackupAndExport() {
        let app = launch(tab: "设置", extra: ["-stage36-backup-test"])
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 10))
        reveal(app.buttons["settingsBackup"], app)
        app.buttons["settingsBackup"].tap()
        XCTAssertTrue(app.buttons["backupCreate"].waitForExistence(timeout: 5))
        app.buttons["backupCreate"].tap()
        XCTAssertTrue(app.staticTexts["backupSaved"].waitForExistence(timeout: 10))
        attach(app, "backup")
        app.buttons["backupChoose"].tap()
        XCTAssertTrue(app.buttons["backupRestore"].waitForExistence(timeout: 5))
        attach(app, "backup read")
        app.buttons["backupRestore"].tap()
        XCTAssertTrue(app.alerts.buttons["替换"].waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["settingsExportCSV"].waitForExistence(timeout: 5))
        app.buttons["settingsExportCSV"].tap()
        XCTAssertTrue(any("csvPreviewCount", app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["csvClose"].exists)
        attach(app, "export")
        app.buttons["csvStartDate"].tap()
        XCTAssertTrue(any("csvStartDateCalendar", app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testImportSaysHowManyBeforeWriting() {
        let headers = ["日期", "类型", "资金往来用途", "分类", "内容", "实际个人收支", "币种", "所在地", "支付方式",
                       "账户1", "账户1币种", "账户1变化", "账户2", "账户2币种", "账户2变化", "实际扣款", "实际扣款币种",
                       "待补充状态", "从账户", "从金额", "从币种", "到账户", "到金额", "到币种", "商家/地点", "备注",
                       "结清状态", "记录时间", "最后修改时间"]
        let rows = [["日期": "2026-09-01", "类型": "支出", "分类": "正餐", "内容": "拉面", "实际个人收支": "-1480.00", "币种": "JPY", "所在地": "日本"],
                    ["日期": "2026-11-30", "类型": "收入", "分类": "其他收入", "内容": "红包", "实际个人收支": "50.00", "币种": "SGD", "所在地": "新加坡"]]
        let text = "\u{FEFF}" + ([headers] + rows.map { row in headers.map { row[$0] ?? "" } })
            .map { $0.map { "\"\($0)\"" }.joined(separator: ",") + "\r\n" }.joined()
        let app = launch(tab: "设置", extra: ["-stage30-import-test"],
                         environment: ["STAGE30_IMPORT_CSV": Data(text.utf8).base64EncodedString(), "STAGE30_IMPORT_NAME": "旧账本.csv"])
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 10))
        reveal(app.buttons["settingsImportCSV"], app)
        app.buttons["settingsImportCSV"].tap()
        XCTAssertTrue(app.buttons["importChooseFile"].waitForExistence(timeout: 5))
        attach(app, "import start")
        app.buttons["importChooseFile"].tap()
        XCTAssertTrue(any("importRowCount", app).waitForExistence(timeout: 5))
        attach(app, "import")
        reveal(app.buttons["importConfirm"], app)
        app.buttons["importConfirm"].tap()
        XCTAssertTrue(app.staticTexts["importDone"].waitForExistence(timeout: 5))
        attach(app, "import done")
    }

    @MainActor
    func testEditingAnAccountKeepsItsQuestions() {
        let app = launch(tab: "账户")
        XCTAssertTrue(any("accountCurrentTotal-SGD", app).waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'accountRow-' OR identifier BEGINSWITH 'accountEdit-'"))
            .firstMatch.tap()
        XCTAssertTrue(app.textFields["accountName"].waitForExistence(timeout: 5))
        attach(app, "edit account")
        app.buttons["accountAliasAdd"].tap()
        reveal(app.buttons["accountDelete"], app)
        attach(app, "edit account end")
        app.buttons["accountDelete"].tap()
        cancelCentered(nil, "delete account asked", app)
        XCTAssertTrue(app.textFields["accountName"].exists || app.buttons["accountDelete"].exists)
    }

    // MARK: Confirmations in the middle of the screen

    /// One system alert, centred, with 取消; nothing happens when cancelled.
    @MainActor
    private func cancelCentered(_ title: String?, _ shot: String, _ app: XCUIApplication) {
        let alert = title.map { app.alerts[$0] } ?? app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), shot)
        XCTAssertEqual(app.alerts.count, 1)
        XCTAssertEqual(alert.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(alert.frame.midY, app.frame.midY, accuracy: 160)
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, shot)
        alert.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testDeletingARecordAsksInTheMiddle() {
        let app = launch(tab: "账本")
        let row = any("savedTransactionRow", app)
        XCTAssertTrue(app.buttons["range-month"].waitForExistence(timeout: 10))
        app.buttons["range-month"].tap()
        reveal(row, app)
        row.tap()
        XCTAssertTrue(any("transactionDetailTitle", app).waitForExistence(timeout: 5))
        let title = any("transactionDetailTitle", app).label
        reveal(app.buttons["transactionDetailDelete"], app)
        app.buttons["transactionDetailDelete"].tap()
        cancelCentered("删除这笔交易？", "delete record asked", app)
        app.buttons["transactionDetailEdit"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        reveal(app.buttons["deleteTransaction"], app)
        app.buttons["deleteTransaction"].tap()
        cancelCentered("删除这笔交易？", "delete in the editor asked", app)
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.buttons["transactionDetailDelete"].waitForExistence(timeout: 5))
        app.buttons["transactionDetailDelete"].tap()
        app.alerts.firstMatch.buttons["删除交易"].firstMatch.tap()
        XCTAssertTrue(any("transactionDetailTitle", app).waitForNonExistence(timeout: 5), title)
    }

    @MainActor
    func testDeletingATransferAsksInTheMiddle() {
        let app = launch()
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        app.buttons["chatManualEntry"].tap()
        XCTAssertTrue(app.buttons["manualType-exchange"].waitForExistence(timeout: 5))
        app.buttons["manualType-exchange"].tap()
        app.buttons["transferFromAccount"].tap()
        app.buttons["DBS Debit"].tap()
        app.buttons["transferToAccount"].tap()
        app.buttons["Cash"].tap()
        app.textFields["transferFromAmount"].tap()
        app.textFields["transferFromAmount"].typeText("77")
        app.buttons["keyboardDone"].tap()
        app.buttons["manualSave"].tap()
        XCTAssertTrue(any("chatPosted", app).waitForExistence(timeout: 5))
        app.tabBars.buttons["账本"].tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'savedTransactionRow' AND label CONTAINS '77.00'")).firstMatch
        reveal(row, app)
        row.tap()
        XCTAssertTrue(app.buttons["transactionDetailEdit"].waitForExistence(timeout: 5))
        app.buttons["transactionDetailEdit"].tap()
        XCTAssertTrue(app.buttons["transferSave"].waitForExistence(timeout: 5))
        reveal(app.buttons["transferDelete"], app)
        app.buttons["transferDelete"].tap()
        cancelCentered("删除这笔兑换／转账？", "delete transfer asked", app)
        XCTAssertTrue(app.buttons["transferSave"].exists)
    }

    @MainActor
    func testRemovingTheKeyAsksInTheMiddle() {
        let app = launch(tab: "设置", extra: ["-stage20-settings-test"],
                         environment: ["STAGE20_SETTINGS_ID": UUID().uuidString])
        XCTAssertTrue(app.buttons["aiProviderLink"].waitForExistence(timeout: 10))
        reveal(app.buttons["aiProviderLink"], app)
        app.buttons["aiProviderLink"].tap()
        let input = app.secureTextFields["openAIKeyInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        reveal(input, app)
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(UUID().uuidString + "\n")
        app.buttons["openAISettingsSave"].tap()
        let remove = app.buttons["openAIKeyRemove"]
        reveal(remove, app)
        remove.tap()
        cancelCentered("移除本机保存的 API Key？", "remove key asked", app)
        XCTAssertTrue(remove.exists)
        remove.tap()
        app.alerts.firstMatch.buttons["移除"].firstMatch.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
    }

    // MARK: Light, English and the largest text

    /// Walks through every tab and the common sheets; `-stage28…` and
    /// `-stage20…` keep the settings pages away from the real preferences.
    @MainActor
    private func walk(_ prefix: String, english: Bool = false, dark: Bool = false, largest: Bool = false) {
        let app = launch(english: english, dark: dark, largest: largest,
                         extra: ["-stage20-settings-test", "-stage28-notification-test"],
                         environment: ["STAGE20_SETTINGS_ID": UUID().uuidString, "STAGE28_NOTIFICATION_ID": UUID().uuidString,
                                       "STAGE28_PERMISSION": "allowed"])
        func tab(_ index: Int) { app.tabBars.buttons.element(boundBy: index).tap() }
        func back() { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(app.buttons["chatManualEntry"].waitForExistence(timeout: 15))
        attach(app, prefix + " chat")
        app.buttons["chatManualEntry"].tap()
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        attach(app, prefix + " entry")
        app.buttons["manualType-exchange"].tap()
        XCTAssertTrue(app.buttons["transferFromAccount"].waitForExistence(timeout: 5))
        attach(app, prefix + " transfer")
        app.navigationBars.buttons.firstMatch.tap()

        tab(1)
        XCTAssertTrue(any("summaryExpense-SGD", app).waitForExistence(timeout: 10))
        let month = app.buttons["range-month"]
        for _ in 0..<3 where !month.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        month.tap()
        attach(app, prefix + " ledger")
        let category = app.buttons["summaryExpenseCategory-meal"].firstMatch
        reveal(category, app)
        category.tap()
        XCTAssertTrue(any("categoryDetailTotal", app).waitForExistence(timeout: 5))
        attach(app, prefix + " category")
        let row = any("categoryTransactionRow", app)
        reveal(row, app)
        row.tap()
        XCTAssertTrue(any("transactionDetailTitle", app).waitForExistence(timeout: 5))
        attach(app, prefix + " detail")

        tab(2)
        XCTAssertTrue(any("accountCurrentTotal-SGD", app).waitForExistence(timeout: 10))
        attach(app, prefix + " accounts")
        let account = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'accountRow-'")).firstMatch
        reveal(account, app)
        account.tap()
        XCTAssertTrue(app.textFields["accountName"].waitForExistence(timeout: 5))
        attach(app, prefix + " account")
        app.buttons["accountCancel"].tap()

        tab(3)
        XCTAssertTrue(app.buttons["interface-beta"].waitForExistence(timeout: 5))
        attach(app, prefix + " settings")
        for (link, name) in [("aiProviderLink", "ai"), ("dailyNotificationSettingsLink", "reminder"),
                             ("settingsBackup", "backup"), ("settingsExportCSV", "export"), ("settingsImportCSV", "import")] {
            let button = app.buttons[link]
            for _ in 0..<14 where !(button.exists && button.isHittable) { app.swipeUp(velocity: .slow) }
            button.tap()
            XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5))
            _ = button.waitForNonExistence(timeout: 3)
            attach(app, prefix + " " + name)
            back()
            XCTAssertTrue(button.waitForExistence(timeout: 5))
        }
    }

    @MainActor func testLightPages() { walk("light") }
    @MainActor func testEnglishPages() { walk("english", english: true, dark: true) }
    @MainActor func testLargestTextPages() { walk("largest", dark: true, largest: true) }
}
