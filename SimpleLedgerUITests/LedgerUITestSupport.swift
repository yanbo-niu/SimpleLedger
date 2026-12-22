import XCTest

/// Ledger navigation shared by UI tests: a ledger row opens the read-only
/// transaction detail page, whose "编辑" button opens the edit form.
enum LedgerUITestSupport {
    /// Opens a formal transaction's edit form from its ledger row.
    @MainActor
    static func openEditor(_ row: XCUIElement, in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) {
        app.openTransactionEditor(row, file: file, line: line)
    }

    /// Leaves the edit form without saving and returns to the ledger.
    @MainActor
    static func cancelEditor(in app: XCUIApplication) {
        app.navigationBars.buttons["取消"].tap()
        app.confirmDiscardIfAsked()
        app.returnToLedger()
    }

    /// The summary card sits at the top of the ledger.
    @MainActor
    static func openSummary(in app: XCUIApplication) {
        app.returnToLedger()
        let title = app.staticTexts["summaryPeriodTitle"]
        for _ in 0..<4 where !(title.exists && title.isHittable) { app.swipeDown() }
    }

    /// 3.0: the summary card lists one row per currency with records; with no
    /// spending it shows 暂无支出. "0.00" asserts the empty line.
    @MainActor
    static func assertSGDExpense(_ app: XCUIApplication, _ amount: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        assertSummaryRow(app, id: amount == "0.00" ? "summaryExpenseEmpty" : "summaryExpense-SGD",
                         value: amount == "0.00" ? nil : "SGD \(amount)", file: file, line: line)
    }

    @MainActor
    static func assertSGDIncome(_ app: XCUIApplication, _ amount: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        assertSummaryRow(app, id: amount == "0.00" ? "summaryIncomeEmpty" : "summaryIncome-SGD",
                         value: amount == "0.00" ? nil : "+SGD \(amount)", file: file, line: line)
    }

    @MainActor
    private static func assertSummaryRow(_ app: XCUIApplication, id: String, value: String?,
                                         file: StaticString, line: UInt) {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<4 where !row.exists { app.swipeDown() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(id) missing", file: file, line: line)
        if let value { XCTAssertEqual(row.value as? String, value, id, file: file, line: line) }
    }
}

extension XCUIApplication {
    /// 3.6: closing a form with something typed asks first.
    @MainActor
    func confirmDiscardIfAsked() {
        let alert = alerts["放弃已填的内容？"]
        if alert.waitForExistence(timeout: 1.5) { alert.buttons["放弃"].tap() }
    }

    /// Ledger row → detail page → 编辑.
    @MainActor
    func openTransactionEditor(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        row.tap()
        let edit = buttons["transactionDetailEdit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), file: file, line: line)
        edit.tap()
        XCTAssertTrue(navigationBars["编辑交易"].waitForExistence(timeout: 3), file: file, line: line)
    }

    /// After the edit sheet closes, step back from the detail page if it is still shown.
    @MainActor
    func returnToLedger(file: StaticString = #filePath, line: UInt = #line) {
        let detail = descendants(matching: .any)["transactionDetail"]
        if navigationBars["账本"].waitForExistence(timeout: 1) && !detail.exists { return }
        if detail.waitForExistence(timeout: 2) {
            navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(navigationBars["账本"].waitForExistence(timeout: 5), file: file, line: line)
        scrollToLedgerTransactions()
    }

    /// Opens the ledger from the home toolbar and scrolls to its transaction list.
    @MainActor
    func openLedger(file: StaticString = #filePath, line: UInt = #line) {
        let button = navigationBars.buttons["账本"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), file: file, line: line)
        button.tap()
        // A tap while a sheet is still dismissing can be dropped; retry once.
        if !navigationBars["账本"].waitForExistence(timeout: 3), button.exists, button.isHittable { button.tap() }
        XCTAssertTrue(navigationBars["账本"].waitForExistence(timeout: 5), file: file, line: line)
        scrollToLedgerTransactions()
    }

    /// The summary card and all 14 category rows come first; rows below the
    /// fold are not in the accessibility tree until scrolled into view.
    @MainActor
    func scrollToLedgerTransactions() {
        let header = staticTexts.matching(identifier: "ledgerDateHeader").firstMatch
        let empties = [staticTexts["暂无交易"], staticTexts["ledgerRangeEmpty"]]
        let limit = windows.firstMatch.frame.height * 0.45
        var lastY: CGFloat?
        for _ in 0..<10 {
            if empties.contains(where: { $0.exists && $0.isHittable }) { return }
            if header.exists && header.isHittable {
                let y = header.frame.minY
                // Stop once the list is in the upper part, or a swipe no longer moves it (short list).
                if y < limit || lastY.map({ abs($0 - y) < 1 }) == true { return }
                lastY = y
            }
            swipeUp()
        }
    }

    /// Payment is a row of chips; each chip's label matches the former picker option.
    @MainActor
    func chooseManualPayment(_ option: String, file: StaticString = #filePath, line: UInt = #line) {
        let chip = buttons[option].firstMatch
        if keyboards.count > 0, toolbars.buttons["完成"].firstMatch.exists {
            toolbars.buttons["完成"].firstMatch.tap()
        }
        let height = windows.firstMatch.frame.height
        // 3.1 按原文记账: the pinned note card covers the top of the form.
        let card = descendants(matching: .any)["manualSourceText"]
        let underCard = { card.exists && chip.frame.minY < card.frame.maxY + 24 }
        let atBottomEdge = { chip.exists && chip.frame.maxY > height - 40 }
        for attempt in 0..<10 where !(chip.exists && chip.isHittable) || underCard() || atBottomEdge() {
            // The chips sit mid-form: scroll back up if the form was scrolled past them. Rows off
            // the screen do not exist, so on a small iPhone look above first, then below.
            let above = chip.exists ? chip.frame.minY < height / 2 : attempt < 3
            if above { swipeDown() } else { swipeUp() }
        }
        XCTAssertTrue(chip.waitForExistence(timeout: 3), file: file, line: line)
        chip.tap()
        let selected = NSPredicate(format: "isSelected == true")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: chip)], timeout: 2) != .completed {
            chip.tap()
        }
        XCTAssertTrue(chip.isSelected, "付款方式“\(option)”未被选中：\(debugDescription)", file: file, line: line)
    }
}

extension XCTestCase {
    /// Lets a scroll settle before retrying a tap that landed mid-deceleration.
    func sleepBriefly() {
        let settle = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { settle.fulfill() }
        wait(for: [settle], timeout: 2)
    }
}
