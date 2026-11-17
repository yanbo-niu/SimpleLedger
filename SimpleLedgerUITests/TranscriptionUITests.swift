import XCTest

/// Explicitly selected UUID stores and a DEBUG parser isolate both data and
/// networking. All original records are created through the real home screen.
final class TranscriptionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testSingleTranscriptionPersistsMultiplePendingCandidatesWithoutPosting() {
        let app = launchIsolatedApp()
        let memo = "Stage22 单条 今天午饭5.8，饮料2元。"
        saveMemo(memo, in: app)
        openHistory(app)
        let original = row(memo, in: app)
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        let timestamp = sourceTimestamp(from: original.value as? String ?? "")
        XCTAssertFalse(timestamp.isEmpty)

        // Browsing and relaunching do not invoke the injected successful parser.
        selectFilter("待确认", in: app)
        assertRecordCount(0, in: app)
        app.terminate()
        app.launch()
        openHistory(app)
        XCTAssertTrue(row(memo, in: app).label.contains("未转录"))
        XCTAssertTrue((row(memo, in: app).value as? String ?? "").contains(timestamp))
        app.swipeTranscribeFirst()
        waitForTranscription(in: app)
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
        XCTAssertTrue((row(memo, in: app).value as? String ?? "").contains(timestamp))
        openCandidates(in: app)
        assertDetailTimestamp(timestamp, in: app)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Stage22 persisted pending candidates"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        assertTwoCandidates(in: app)

        app.terminate()
        app.launch()
        openHistory(app)
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
        XCTAssertTrue((row(memo, in: app).value as? String ?? "").contains(timestamp))
        XCTAssertFalse(app.buttons["rawEntryTranscribeSingle"].exists)
        // A pending card offers 编辑／删除(=不入账) only; deleting the original
        // stays unavailable (the deleter's protection is covered by unit tests).
        app.buttons["candidateEdit0"].firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["pendingSwipeDiscard"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["rawEntrySwipeDelete"].exists)
        app.staticTexts["rawEntryHistoryCount"].tap()
        assertRecordCount(1, in: app)
        openCandidates(in: app)
        assertDetailTimestamp(timestamp, in: app)
        assertTwoCandidates(in: app)
        backToHome(in: app)
        assertNoFinancialPosting(in: app)
    }

    @MainActor
    func testBatchKeepsPartialSuccessFailureAndUnselectedSourceWithoutAutomaticRetry() {
        let app = launchIsolatedApp()
        let success = "Stage22 批量成功 今天午饭5.8，饮料2元。"
        let failure = "Stage22 网络失败 今天午饭5.8，饮料2元。"
        let unselected = "Stage22 未选择 今天午饭5.8，饮料2元。"
        for memo in [success, failure, unselected] { saveMemo(memo, in: app) }
        openHistory(app)
        app.buttons["rawEntrySelect"].tap()
        XCTAssertFalse(app.buttons["rawEntryTranscribeSelected"].isEnabled)
        row(success, in: app).tap()
        row(failure, in: app).tap()
        XCTAssertEqual(app.staticTexts["rawEntrySelectionCount"].label, "已选 2 / 共 3 条")
        app.buttons["rawEntryTranscribeSelected"].tap()
        waitForTranscription(in: app)
        selectFilter("未转录", in: app)
        assertRecordCount(2, in: app)
        XCTAssertTrue(row(failure, in: app).label.contains("转录失败"))
        XCTAssertTrue(row(failure, in: app).label.contains("无法连接网络"))
        XCTAssertTrue(row(unselected, in: app).label.contains("未转录"))
        let failureLabel = row(failure, in: app).label
        let unselectedLabel = row(unselected, in: app).label
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
        XCTAssertTrue(row(success, in: app).exists)

        // The transport can now succeed; restart/foreground must still retain
        // the failure until the user explicitly chooses it again.
        app.terminate()
        app.launchEnvironment["STAGE22_NETWORK_AVAILABLE"] = "1"
        app.launch()
        openHistory(app)
        XCTAssertEqual(row(failure, in: app).label, failureLabel)
        XCTAssertEqual(row(unselected, in: app).label, unselectedLabel)
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
        selectFilter("未转录", in: app)
        app.buttons["rawEntrySelect"].tap()
        row(failure, in: app).tap()
        app.buttons["rawEntryTranscribeSelected"].tap()
        waitForTranscription(in: app)
        selectFilter("待确认", in: app)
        assertRecordCount(2, in: app)
        XCTAssertTrue(findRow(success, in: app))
        XCTAssertTrue(findRow(failure, in: app))
        selectFilter("未转录", in: app)
        assertRecordCount(1, in: app)
        XCTAssertEqual(row(unselected, in: app).label, unselectedLabel)
        app.buttons["rawEntryMore"].tap()
        app.buttons["rawEntryShowApproved"].tap()
        XCTAssertTrue(app.navigationBars["已入账"].waitForExistence(timeout: 5))
        assertRecordCount(0, in: app)
        backToHome(in: app)
        assertNoFinancialPosting(in: app)
    }

    @MainActor
    func testInterruptedProcessingRecoversLocallyAndWaitsForExplicitRetry() {
        let app = launchIsolatedApp(delaySeconds: 30)
        let memo = "Stage22 中断恢复 今天午饭5.8，饮料2元。"
        saveMemo(memo, in: app)
        openHistory(app)
        let timestamp = sourceTimestamp(from: row(memo, in: app).value as? String ?? "")
        app.swipeTranscribeFirst()
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "STAGE22_DELAY_SECONDS")
        app.launch()
        // 2.7: a run stopped by closing the app is offered to continue at launch.
        let prompt = app.alerts["有 1 条记录未完成转录"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["稍后"].tap()
        openHistory(app)
        let recovered = row(memo, in: app)
        XCTAssertTrue(recovered.waitForExistence(timeout: 5))
        XCTAssertTrue((recovered.value as? String ?? "").contains(timestamp))
        XCTAssertTrue(recovered.label.contains("转录未完成"))
        XCTAssertFalse(progress.exists)
        selectFilter("待确认", in: app)
        assertRecordCount(0, in: app)
        selectFilter("未转录", in: app)
        app.swipeTranscribeFirst()
        waitForTranscription(in: app)
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
        XCTAssertTrue((row(memo, in: app).value as? String ?? "").contains(timestamp))
        openCandidates(in: app)
        assertTwoCandidates(in: app)
    }

    /// 2.7: leaving the app mid-transcription no longer stops or fails it.
    @MainActor
    func testTranscriptionContinuesAfterLeavingTheAppAndReturning() {
        let app = launchIsolatedApp(delaySeconds: 4)
        let memo = "Stage22 后台继续 今天午饭5.8，饮料2元。"
        saveMemo(memo, in: app)
        openHistory(app)
        app.swipeTranscribeFirst()
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(6)
        app.activate()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        waitForTranscription(in: app)
        XCTAssertFalse(row(memo, in: app).exists && row(memo, in: app).label.contains("转录失败"))
        selectFilter("待确认", in: app)
        assertRecordCount(1, in: app)
    }

    @MainActor
    private func launchIsolatedApp(delaySeconds: Int? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        if let delaySeconds { app.launchEnvironment["STAGE22_DELAY_SECONDS"] = String(delaySeconds) }
        app.launch()
        return app
    }

    @MainActor
    private func saveMemo(_ memo: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func openHistory(_ app: XCUIApplication) {
        app.tapHomeHistory()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["rawEntryHistoryFilter"].buttons["未转录"].isSelected)
    }

    @MainActor
    private func selectFilter(_ title: String, in app: XCUIApplication) {
        let button = app.segmentedControls["rawEntryHistoryFilter"].buttons[title]
        // The segments scroll with the list; return to the top first.
        for _ in 0..<10 where !(button.exists && button.isHittable) { app.swipeDown() }
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        if !button.isSelected { sleepBriefly(); button.tap() }
        XCTAssertTrue(button.isSelected)
    }

    @MainActor
    private func row(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Inline review makes the 待确认 list long; scroll until the original appears.
    @MainActor
    private func findRow(_ text: String, in app: XCUIApplication) -> Bool {
        let element = row(text, in: app)
        for _ in 0..<8 where !element.exists { app.swipeUp() }
        for _ in 0..<8 where !element.exists { app.swipeDown() }
        return element.exists
    }

    @MainActor
    private func assertRecordCount(_ count: Int, in app: XCUIApplication) {
        let text = app.staticTexts["rawEntryHistoryCount"]
        let expected = NSPredicate(format: "label == %@", "共 \(count) 条")
        expectation(for: expected, evaluatedWith: text)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    private func waitForTranscription(in app: XCUIApplication) {
        // Counts and persisted statuses below are the actual outcome assertions.
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForNonExistence(timeout: 10))
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        let ready = NSPredicate(format: "exists == true AND enabled == true")
        expectation(for: ready, evaluatedWith: filter)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    private func openCandidates(in app: XCUIApplication) {
        // Candidates are reviewed inline in the 待确认 section, below the original.
        let approve = app.buttons["candidateApprove"].firstMatch
        for _ in 0..<6 where !approve.exists { app.swipeUp() }
        XCTAssertTrue(approve.waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertTwoCandidates(in app: XCUIApplication) {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "candidateEdit"))
        expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: rows)
        waitForExpectations(timeout: 5)
        for description in ["Stage22 午饭候选", "Stage22 饮料候选"] {
            let text = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", description)).firstMatch
            for _ in 0..<3 {
                if text.exists { break }
                app.swipeUp()
            }
            XCTAssertTrue(text.waitForExistence(timeout: 3))
        }
        XCTAssertEqual(app.textFields.count, 0)
        XCTAssertEqual(app.datePickers.count, 0)
        XCTAssertTrue(app.buttons["candidateApprove"].exists)
        XCTAssertFalse(app.buttons["保存修改"].exists)
        app.swipeDown()
        app.swipeDown()
    }

    @MainActor
    private func assertDetailTimestamp(_ timestamp: String, in app: XCUIApplication) {
        let text = app.descendants(matching: .any).matching(identifier: "candidateSourceTimestamp").firstMatch
        for _ in 0..<4 {
            if text.exists { break }
            app.swipeDown()
        }
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        XCTAssertTrue(text.label.contains(timestamp) || (text.value as? String)?.contains(timestamp) == true)
    }

    @MainActor
    private func backToHome(in app: XCUIApplication) {
        for _ in 0..<3 {
            if app.navigationBars["简记"].exists { return }
            let exit = app.navigationBars.buttons["candidateSaveAndExit"]
            if app.navigationBars["待确认候选"].exists && exit.exists { exit.tap() }
            else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        }
        XCTAssertTrue(app.navigationBars["简记"].exists)
    }

    @MainActor
    private func assertNoFinancialPosting(in app: XCUIApplication) {
        app.openLedger()
        XCTAssertTrue(app.staticTexts["暂无交易"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "savedTransactionRow").count, 0)
        LedgerUITestSupport.openSummary(in: app)
        for (id, expected) in [("summaryExpense", "SGD 0.00"), ("summaryExpenseCount", "0 笔")] {
            let value = app.descendants(matching: .any).matching(identifier: id).firstMatch
            XCTAssertTrue(value.waitForExistence(timeout: 5))
            XCTAssertEqual(value.value as? String, expected)
        }
        backToHome(in: app)
        app.navigationBars.buttons["账户"].tap()
        XCTAssertTrue(app.staticTexts["暂无 SGD 账户"].waitForExistence(timeout: 5))
    }

    private func sourceTimestamp(from label: String) -> String {
        let expression = try! NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}"#)
        let range = NSRange(label.startIndex..<label.endIndex, in: label)
        guard let match = expression.firstMatch(in: label, range: range),
              let result = Range(match.range, in: label) else { return "" }
        return String(label[result])
    }
}
