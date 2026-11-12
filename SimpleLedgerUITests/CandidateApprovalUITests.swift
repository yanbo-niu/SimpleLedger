import XCTest

/// Uses the real local review/publish flow with a DEBUG-only parser and UUID store.
final class CandidateApprovalUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCandidateEditingAdditionDeletionAndValidationSurviveRestartWithoutPosting() {
        let app = launchIsolatedApp()
        let memo = "Stage23 复核 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)

        tapVisible(app.buttons["candidateEdit0"], in: app)
        replace(app, field: app.textFields["candidateDescription"], with: "Stage23 取消的修改")
        app.buttons["candidateCancelEdit"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        tapVisible(app.buttons["candidateEdit0"], in: app)
        XCTAssertEqual(app.textFields["candidateDescription"].value as? String, "Stage22 午饭候选")
        replace(app, field: app.textFields["candidateDescription"], with: "Stage23 已修正午饭")
        replace(app, field: app.textFields["candidateActual"], with: "8.50")
        dismissKeyboard(app)
        choose("candidateCategory", option: "交通", in: app)
        choose("candidatePayment", option: "人民币支付", in: app)
        app.buttons["candidateSave"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        deleteCandidate(1, in: app)
        assertCandidateCount(1, in: app)

        tapVisible(app.buttons["candidateAdd"], in: app)
        XCTAssertTrue(app.navigationBars["添加候选"].waitForExistence(timeout: 5))
        replace(app, field: app.textFields["candidateDescription"], with: "Stage23 手动补充")
        // Missing date/type/amount remain unknown when saved, never fabricated as zero.
        app.buttons["candidateSave"].tap()
        assertCandidateCount(2, in: app)
        XCTAssertTrue(app.staticTexts["需要补充"].exists)
        tapVisible(app.buttons["candidateApprove"], in: app)
        let failure = app.alerts["无法完成操作"]
        XCTAssertTrue(failure.waitForExistence(timeout: 3))
        XCTAssertTrue(failure.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "缺失信息")).firstMatch.exists)
        failure.buttons["知道了"].firstMatch.tap()
        XCTAssertFalse(app.alerts["确认处理这组候选？"].exists)

        app.terminate()
        app.launch()
        openHistory(app)
        selectFilter("待确认", in: app)
        assertCandidateCount(2, in: app)
        tapVisible(app.buttons["candidateEdit0"], in: app)
        XCTAssertEqual(app.textFields["candidateDescription"].value as? String, "Stage23 已修正午饭")
        XCTAssertEqual(app.textFields["candidateActual"].value as? String, "8.50")
        XCTAssertTrue(app.segmentedControls["candidateActualSign"].buttons["负数（−）"].isSelected)
        let payment = app.buttons["candidatePayment"]
        scrollTo(payment, in: app)
        XCTAssertTrue(payment.label.contains("人民币支付") || (payment.value as? String) == "人民币支付")
        app.buttons["candidateCancelEdit"].tap()
        tapVisible(app.buttons["candidateEdit1"], in: app)
        XCTAssertEqual(app.textFields["candidateDescription"].value as? String, "Stage23 手动补充")
        XCTAssertEqual(app.textFields["candidateActual"].value as? String, "待补充")
        setSwitch("candidateHasDate", on: true, in: app)
        XCTAssertTrue(app.datePickers["candidateDate"].exists)
        choose("candidateType", option: "个人支出", in: app)
        choose("candidateCategory", option: "正餐", in: app)
        replace(app, field: app.textFields["candidateActual"], with: "3.00")
        dismissKeyboard(app)
        setSwitch("candidateResolveIssues", on: true, in: app)
        app.buttons["candidateSave"].tap()
        assertCandidateCount(2, in: app)
        tapVisible(app.buttons["candidateApprove"], in: app)
        let confirmation = app.alerts["确认处理这组候选？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["继续检查"].firstMatch.tap()
        XCTAssertTrue(app.buttons["candidateApprove"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage23 reviewed candidates remain pending"
        shot.lifetime = .keepAlways
        add(shot)
        goHome(app)
        assertEmptyLedgerAndSummary(app)
    }

    @MainActor
    func testExplicitGroupApprovalUpdatesHistoryLedgerAndSummaryOnceAfterRestart() {
        let app = launchIsolatedApp()
        let memo = "Stage23 批准 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)
        tapVisible(app.buttons["candidateApprove"], in: app)
        let confirmation = app.alerts["确认处理这组候选？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["继续检查"].firstMatch.tap()
        goHome(app)
        assertEmptyLedgerAndSummary(app)
        goHome(app)
        openHistory(app)
        selectFilter("待确认", in: app)
        tapVisible(app.buttons["candidateApprove"], in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["确认批准 2 笔"].firstMatch.tap()
        expectCount(0, in: app)
        XCTAssertFalse(app.buttons["candidateApprove"].exists)
        XCTAssertFalse(app.buttons["candidateAdd"].exists)
        selectFilter("已入账", in: app)
        XCTAssertTrue(historyRow(memo, in: app).label.contains("已批准入账"))
        XCTAssertTrue(app.staticTexts["已入账 2 笔"].exists)
        XCTAssertFalse(app.buttons["rawEntryTranscribeSingle"].exists)

        app.terminate()
        app.launch()
        app.openLedger()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        let lunch = rows.matching(NSPredicate(format: "label CONTAINS %@", "Stage22 午饭候选")).firstMatch
        XCTAssertTrue(lunch.label.contains("5.80"))
        LedgerUITestSupport.openEditor(lunch, in: app)
        XCTAssertEqual(app.textFields["manualAmount"].value as? String, "5.80")
        LedgerUITestSupport.cancelEditor(in: app)
        LedgerUITestSupport.openSummary(in: app)
        assertSummary("summaryExpense", equals: "SGD 7.80", in: app)
        assertSummary("summaryExpenseCount", equals: "2 笔", in: app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage23 approved group summary"
        shot.lifetime = .keepAlways
        add(shot)
        goHome(app)
        openHistory(app)
        selectFilter("已入账", in: app)
        historyRow(memo, in: app).tap()
        XCTAssertTrue(app.navigationBars["处理结果"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["candidateApprove"].exists)
        XCTAssertFalse(app.buttons["candidateEdit0"].exists)
    }

    @MainActor
    func testRemovingEveryCandidateRequiresExplicitNoPostingCompletion() {
        let app = launchIsolatedApp()
        let memo = "Stage23 无需入账 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)
        for index in [1, 0] {
            deleteCandidate(index, in: app)
        }
        assertCandidateCount(0, in: app)
        XCTAssertEqual(app.buttons["candidateApprove"].label, "确认无需入账")
        tapVisible(app.buttons["candidateApprove"], in: app)
        let confirmation = app.alerts["确认处理这组候选？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["继续检查"].firstMatch.tap()
        app.terminate()
        app.launch()
        openHistory(app)
        selectFilter("待确认", in: app)
        assertCandidateCount(0, in: app)
        tapVisible(app.buttons["candidateApprove"], in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["确认无需入账"].firstMatch.tap()
        expectCount(0, in: app)
        selectFilter("已入账", in: app)
        XCTAssertTrue(historyRow(memo, in: app).label.contains("已处理，无需入账"))
        goHome(app)
        assertEmptyLedgerAndSummary(app)
    }

    @MainActor
    func testInlineReviewAutosavesEditsWithAddCandidateBelowLastCandidate() {
        let app = launchIsolatedApp()
        let memo = "UI调整 自动保存 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)

        // Review happens in the 待确认 section; there is no separate page or save-and-exit.
        XCTAssertFalse(app.navigationBars["待确认候选"].exists)
        XCTAssertFalse(app.buttons["candidateSaveAndExit"].exists)
        XCTAssertTrue(app.buttons["candidateApprove"].label.contains("批准这 2 笔"))

        let addCandidate = app.buttons["candidateAdd"]
        scrollTo(addCandidate, in: app)
        let lastCandidate = app.buttons["candidateMovements1"]
        XCTAssertTrue(lastCandidate.exists)
        XCTAssertGreaterThan(addCandidate.frame.minY, lastCandidate.frame.maxY)

        tapVisible(app.buttons["candidateEdit0"], in: app)
        replace(app, field: app.textFields["candidateDescription"], with: "UI调整 已改午饭")
        app.buttons["candidateSave"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        deleteCandidate(1, in: app)
        assertCandidateCount(1, in: app)

        app.terminate()
        app.launch()
        openHistory(app)
        selectFilter("待确认", in: app)
        assertCandidateCount(1, in: app)
        XCTAssertTrue(app.staticTexts["UI调整 已改午饭"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Inline pending review"
        shot.lifetime = .keepAlways
        add(shot)
        goHome(app)
        assertEmptyLedgerAndSummary(app)
    }

    @MainActor
    func testBatchApprovalSkipsIncompleteGroupsAndSwipeApprovalNeedsConfirmation() {
        let app = launchIsolatedApp()
        let memos = ["批量A 今天午饭5.8，饮料2元。", "批量B 今天午饭5.8，饮料2元。", "批量C 今天午饭5.8，饮料2元。"]
        for memo in memos { saveMemo(memo, in: app) }
        openHistory(app)
        app.buttons["rawEntrySelect"].tap()
        app.buttons["selectAllToggle"].tap()
        app.buttons["rawEntryTranscribeSelected"].tap()
        waitForTranscription(in: app)
        selectFilter("待确认", in: app)
        expectCount(3, in: app)

        // The newest original (C) is listed first; an incomplete addition blocks it.
        tapVisible(app.buttons["candidateAdd"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["添加候选"].waitForExistence(timeout: 5))
        replace(app, field: app.textFields["candidateDescription"], with: "批量C 待补充")
        app.buttons["candidateSave"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))

        app.buttons["rawEntrySelect"].tap()
        let count = app.staticTexts["rawEntrySelectionCount"]
        XCTAssertEqual(count.label, "已选 0 / 共 2 组可批准")
        let blocked = app.descendants(matching: .any).matching(identifier: "pendingGroupCard")
            .matching(NSPredicate(format: "label CONTAINS %@", "批量C")).firstMatch
        XCTAssertTrue(blocked.exists)
        blocked.tap()
        XCTAssertEqual(count.label, "已选 0 / 共 2 组可批准", "An incomplete group cannot be ticked.")
        app.buttons["selectAllToggle"].tap()
        XCTAssertEqual(count.label, "已选 2 / 共 2 组可批准")
        let approve = app.buttons["pendingBatchApprove"]
        XCTAssertEqual(approve.label, "批准 2 组（4 笔）")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Batch approval selection"
        shot.lifetime = .keepAlways
        add(shot)
        approve.tap()
        let batch = app.alerts["批准所选的组？"]
        XCTAssertTrue(batch.waitForExistence(timeout: 3))
        batch.buttons["继续检查"].firstMatch.tap()
        XCTAssertTrue(approve.exists, "Cancelling keeps the selection and posts nothing.")
        approve.tap()
        XCTAssertTrue(batch.waitForExistence(timeout: 3))
        batch.buttons["确认批准 2 组（4 笔）"].firstMatch.tap()
        let result = app.staticTexts["pendingApprovalResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("已批准 2 组"))
        expectCount(1, in: app)

        // Swipe approval of the remaining group still uses the original confirmation.
        deleteCandidate(2, in: app)
        let original = historyRow("批量C", in: app)
        scrollTo(original, in: app)
        original.swipeLeft()
        let swipe = app.buttons["pendingSwipeApprove"]
        XCTAssertTrue(swipe.waitForExistence(timeout: 3))
        swipe.tap()
        let confirmation = app.alerts["确认处理这组候选？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["继续检查"].firstMatch.tap()
        expectCount(1, in: app)
        original.swipeLeft()
        XCTAssertTrue(swipe.waitForExistence(timeout: 3))
        swipe.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.buttons["确认批准 2 笔"].firstMatch.tap()
        expectCount(0, in: app)

        goHome(app)
        app.openLedger()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 6)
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
    private func waitForTranscription(in app: XCUIApplication) {
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForNonExistence(timeout: 15))
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: filter)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    private func expectCount(_ count: Int, in app: XCUIApplication) {
        let text = app.staticTexts["rawEntryHistoryCount"]
        expectation(for: NSPredicate(format: "label == %@", "共 \(count) 条"), evaluatedWith: text)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    private func deleteCandidate(_ index: Int, in app: XCUIApplication) {
        let card = app.buttons["candidateEdit\(index)"].firstMatch
        scrollTo(card, in: app)
        let delete = app.buttons["candidateDelete\(index)"].firstMatch
        for _ in 0..<3 where !delete.exists { card.swipeLeft() }
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        let deletion = app.alerts["删除这笔候选？"]
        XCTAssertTrue(deletion.waitForExistence(timeout: 3))
        deletion.buttons["删除候选"].firstMatch.tap()
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage22-transcription-test"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func createCandidates(_ memo: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["transactionInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(memo)
        app.buttons["完成"].tap()
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rawEntrySaveSuccess"].waitForExistence(timeout: 3))
        openHistory(app)
        app.swipeTranscribeFirst()
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForNonExistence(timeout: 10))
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: filter)
        waitForExpectations(timeout: 10)
        selectFilter("待确认", in: app)
        assertCandidateCount(2, in: app)
    }

    @MainActor
    private func openHistory(_ app: XCUIApplication) {
        app.tapHomeHistory()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func selectFilter(_ name: String, in app: XCUIApplication) {
        let button = app.segmentedControls["rawEntryHistoryFilter"].buttons[name]
        // The segments scroll with the list; return to the top first.
        for _ in 0..<10 where !(button.exists && button.isHittable) { app.swipeDown() }
        button.tap()
        if !button.isSelected { sleepBriefly(); button.tap() }
        XCTAssertTrue(button.isSelected)
    }

    @MainActor
    private func historyRow(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "rawEntryHistoryRow")
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func assertCandidateCount(_ count: Int, in app: XCUIApplication) {
        let element = app.staticTexts["candidateCount"].firstMatch
        for _ in 0..<8 {
            if element.exists && element.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.label.contains("共 \(count) 笔候选"), element.label)
    }

    @MainActor
    private func assertEmptyLedgerAndSummary(_ app: XCUIApplication) {
        app.openLedger()
        XCTAssertTrue(app.staticTexts["还没有记账记录"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "savedTransactionRow").count, 0)
        LedgerUITestSupport.openSummary(in: app)
        assertSummary("summaryExpense", equals: "SGD 0.00", in: app)
        assertSummary("summaryExpenseCount", equals: "0 笔", in: app)
    }

    @MainActor
    private func assertSummary(_ identifier: String, equals value: String, in app: XCUIApplication) {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertEqual(element.value as? String, value)
    }

    @MainActor
    private func goHome(_ app: XCUIApplication) {
        for _ in 0..<5 {
            if app.navigationBars["简记"].exists { return }
            if app.navigationBars["处理结果"].exists {
                app.navigationBars.buttons["完成"].tap()
            } else {
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
        }
        XCTAssertTrue(app.navigationBars["简记"].exists)
    }

    @MainActor
    private func choose(_ identifier: String, option: String, in app: XCUIApplication) {
        tapVisible(app.buttons[identifier], in: app)
        let choice = app.buttons[option].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 3))
        choice.tap()
    }

    @MainActor
    private func setSwitch(_ identifier: String, on: Bool, in app: XCUIApplication) {
        let element = app.switches[identifier].firstMatch
        scrollTo(element, in: app)
        let actual = element.switches.firstMatch.exists ? element.switches.firstMatch : element
        if (actual.value as? String) != (on ? "1" : "0") { actual.tap() }
        XCTAssertEqual(actual.value as? String, on ? "1" : "0")
    }

    @MainActor
    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication) {
        scrollTo(element, in: app)
        element.tap()
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<9 {
            if isFullyVisible(element, in: app) { return }
            if element.exists && element.frame.minY < contentTop(in: app) {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
        }
        for _ in 0..<9 {
            if isFullyVisible(element, in: app) { return }
            app.swipeDown()
        }
        XCTAssertTrue(isFullyVisible(element, in: app), "无法完整显示 \(element.identifier)")
    }

    @MainActor
    private func contentTop(in app: XCUIApplication) -> CGFloat {
        app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY).max()
            ?? app.windows.firstMatch.frame.minY
    }

    @MainActor
    private func isFullyVisible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists && element.isHittable else { return false }
        let frame = element.frame
        let bounds = app.windows.firstMatch.frame
        // A scrolled picker can remain AX-hittable behind the sheet's navigation
        // bar. Require its complete frame in the visible content before tapping.
        return frame.width > 0 && frame.height > 0
            && frame.minY >= contentTop(in: app) && frame.maxY <= bounds.maxY
            && frame.minX >= bounds.minX && frame.maxX <= bounds.maxX
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        let done = app.toolbars.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }
    }

    @MainActor
    private func replace(_ app: XCUIApplication, field: XCUIElement, with text: String) {
        dismissKeyboard(app)
        scrollTo(field, in: app)
        let value = field.value as? String ?? ""
        let current = value == field.placeholderValue ? "" : value
        // LabeledContent exposes the entire label/value row as the amount
        // field's AX frame. Its center is not the trailing editable amount.
        let isLabeledAmount = field.identifier == "candidateActual"
        if isLabeledAmount {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        } else {
            field.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        if !current.isEmpty {
            if isLabeledAmount {
                // Resolve a fresh frame after keyboard-driven scrolling.
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
                    .press(forDuration: 1.0)
            } else {
                field.press(forDuration: 1.0)
            }
            let selectAll = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"])).firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 3))
            selectAll.tap()
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }
}
