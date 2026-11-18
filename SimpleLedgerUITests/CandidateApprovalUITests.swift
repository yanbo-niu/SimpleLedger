import XCTest

/// Uses the real local review/publish flow with a DEBUG-only parser and UUID store.
final class CandidateApprovalUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCardEditingAdditionDeletionSurviveRestartWithoutPosting() {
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
        XCTAssertTrue(app.staticTexts["SGD ?"].exists)
        XCTAssertFalse(app.buttons["candidateApprove"].isEnabled, "An incomplete card cannot be confirmed.")

        app.terminate()
        app.launch()
        openHistory(app)
        selectFilter("待确认", in: app)
        assertCandidateCount(2, in: app)
        XCTAssertTrue(app.staticTexts["Stage23 已修正午饭"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "2.3 pending card with missing item"
        shot.lifetime = .keepAlways
        add(shot)
        goHome(app)
        assertEmptyLedgerAndSummary(app)
    }

    @MainActor
    func testConfirmPostsOnceAndUndoReturnsTheCardToPending() {
        let app = launchIsolatedApp()
        let memo = "Stage23 批准 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)
        XCTAssertEqual(app.buttons["candidateApprove"].label, "确认 2 笔")
        tapVisible(app.buttons["candidateApprove"], in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists, "A single tap is the approval; no extra dialog.")
        let undo = app.buttons["pendingUndoApproval"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        assertCandidateCount(2, in: app)
        goHome(app)
        assertEmptyLedgerAndSummary(app)

        goHome(app)
        openHistory(app)
        selectFilter("待确认", in: app)
        tapVisible(app.buttons["candidateApprove"], in: app)
        XCTAssertTrue(app.buttons["pendingUndoApproval"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 5))
        openApproved(app)
        XCTAssertTrue(historyRow(memo, in: app).label.contains("已批准入账"))
        XCTAssertTrue(app.staticTexts["已入账 2 笔"].exists)

        app.terminate()
        app.launch()
        app.openLedger()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        LedgerUITestSupport.openSummary(in: app)
        assertSummary("summaryExpense", equals: "SGD 7.80", in: app)
        assertSummary("summaryExpenseCount", equals: "2 笔", in: app)
    }

    @MainActor
    func testDeletingAPendingCardMarksItNoPostingAfterConfirmation() {
        let app = launchIsolatedApp()
        let memo = "Stage23 无需入账 今天午饭5.8，饮料2元。"
        createCandidates(memo, in: app)
        let card = app.buttons["candidateEdit0"]
        scrollTo(card, in: app)
        let discard = app.buttons["pendingSwipeDiscard"]
        for _ in 0..<3 where !discard.exists { card.swipeLeft() }
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.tap()
        let alert = app.alerts["确认此条无需入账？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["取消"].firstMatch.tap()
        assertCandidateCount(2, in: app)

        for _ in 0..<3 where !discard.exists { card.swipeLeft() }
        discard.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["无需入账"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 5))
        openApproved(app)
        XCTAssertTrue(historyRow(memo, in: app).label.contains("已处理，无需入账"))
        goHome(app)
        assertEmptyLedgerAndSummary(app)
    }

    @MainActor
    func testConfirmAllSkipsIncompleteCardsAndSwipeRightConfirms() {
        let app = launchIsolatedApp()
        let memos = ["批量A 今天午饭5.8，饮料2元。", "批量B 今天午饭5.8，饮料2元。", "批量C 今天午饭5.8，饮料2元。"]
        for memo in memos { saveMemo(memo, in: app) }
        openHistory(app)
        let all = app.buttons["rawEntryTranscribeAll"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertEqual(all.label, "全部转录（3）")
        all.tap()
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
        let blocked = app.descendants(matching: .any).matching(identifier: "pendingGroupCard")
            .matching(NSPredicate(format: "label CONTAINS %@", "批量C")).firstMatch
        XCTAssertTrue(blocked.exists)
        XCTAssertTrue(blocked.label.contains("不能批量确认"))
        app.buttons["rawEntryCancelSelection"].tap()

        let confirmAll = app.buttons["pendingConfirmAll"]
        XCTAssertTrue(confirmAll.waitForExistence(timeout: 3))
        XCTAssertEqual(confirmAll.label, "确认全部（2 条）")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "2.3 confirm all"
        shot.lifetime = .keepAlways
        add(shot)
        confirmAll.tap()
        expectCount(1, in: app)

        // Remove the incomplete item, then swipe right to confirm the last card.
        deleteCandidate(2, in: app)
        let card = app.buttons["candidateEdit0"]
        scrollTo(card, in: app)
        let swipe = app.buttons["pendingSwipeApprove"]
        for _ in 0..<3 where !swipe.exists { card.swipeRight() }
        XCTAssertTrue(swipe.waitForExistence(timeout: 3))
        swipe.tap()
        XCTAssertTrue(app.staticTexts["暂无待确认记录"].waitForExistence(timeout: 5))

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
        tapVisible(app.buttons["candidateEdit\(index)"].firstMatch, in: app)
        let delete = app.buttons["candidateDeleteInEditor"]
        scrollTo(delete, in: app)
        delete.tap()
        let deletion = app.alerts["删除此笔？"]
        XCTAssertTrue(deletion.waitForExistence(timeout: 3))
        deletion.buttons["删除"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openApproved(_ app: XCUIApplication) {
        for _ in 0..<5 where !app.buttons["rawEntryMore"].isHittable { app.swipeDown() }
        app.buttons["rawEntryMore"].tap()
        let item = app.buttons["rawEntryShowApproved"]
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        XCTAssertTrue(app.navigationBars["已入账"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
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
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "candidateEdit"))
        expectation(for: NSPredicate(format: "count == %d", count), evaluatedWith: rows)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    private func assertEmptyLedgerAndSummary(_ app: XCUIApplication) {
        app.openLedger()
        XCTAssertTrue(app.staticTexts["暂无交易"].waitForExistence(timeout: 5))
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
