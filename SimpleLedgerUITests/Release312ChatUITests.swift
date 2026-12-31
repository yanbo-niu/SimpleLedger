import XCTest

/// v3.12 Beta 版聊天：点一笔来改、不记这笔、重开后卡片还在、回复逐行出现、点一下马上看全。
final class Release312ChatUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// With motion unless `still`.
    @MainActor
    private func launch(still: Bool = false, extra: [String] = [], languages: String = "(zh-Hans)",
                        environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage22-transcription-test", "-stage-beta-interface",
                               "-AppleLanguages", languages, "-AppleLocale", languages == "(en)" ? "en_SG" : "zh_Hans_SG"]
            + (still ? ["-stage-chat-no-motion"] : []) + extra
        app.launchEnvironment = environment
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func send(_ text: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["chatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText(text)
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
    }

    @MainActor
    private func transcribe(_ app: XCUIApplication) {
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 5))
        // Until the choices have appeared, a tap only shows them.
        Thread.sleep(forTimeInterval: 1)
        app.buttons["chatWay-api"].tap()
    }

    @MainActor
    private func skipFirst(_ app: XCUIApplication, shot: String? = nil) {
        app.buttons.matching(identifier: "chatCandidate").firstMatch.tap()
        let skip = app.buttons["candidateSkip"]
        XCTAssertTrue(app.buttons["candidateSave"].waitForExistence(timeout: 5))
        for _ in 0..<6 where !(skip.exists && skip.isHittable) { app.swipeUp() }
        if let shot { attach(app, shot) }
        skip.tap()
        let confirm = app.alerts.firstMatch.buttons.matching(identifier: "candidateConfirmSkip").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
        if let shot { attach(app, shot + " asked") }
        confirm.tap()
        XCTAssertTrue(app.buttons["candidateSave"].waitForNonExistence(timeout: 5))
    }

    /// Cancelling changes nothing; every record left out: a last word, no 同意.
    @MainActor
    func testLeavingRecordsOutUntilNothingIsLeft() {
        let app = launch(still: true)
        send("Stage22 鸡饭", in: app)
        transcribe(app)
        let title = app.staticTexts["chatCardTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["chatDisagree"].exists)
        // The whole width of the row is the button, also in the empty middle.
        app.buttons.matching(identifier: "chatCandidate").firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["candidateCancelEdit"].waitForExistence(timeout: 5))
        app.buttons["candidateCancelEdit"].tap()
        XCTAssertTrue(app.buttons["candidateCancelEdit"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.label, "一共 2 笔，对吗？")
        skipFirst(app, shot: "skip one")
        XCTAssertTrue(app.staticTexts["一共 1 笔，对吗？"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chatTranscribe"].exists)
        attach(app, "one left")
        skipFirst(app, shot: "skip last")
        XCTAssertTrue(app.staticTexts["好，这次都不记。"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(app.buttons["chatAgree"].exists)
        XCTAssertEqual(app.buttons["chatTranscribe"].label, "转录 1 条")
        XCTAssertTrue(app.staticTexts["Stage22 鸡饭"].exists)
        attach(app, "nothing left")
    }

    /// The card waits through a restart; edited in place; 同意 only once.
    @MainActor
    func testWaitingCardAfterARestartIsEditedAndAgreedOnce() {
        let app = launch()
        send("Stage22 鸡饭", in: app)
        transcribe(app)
        XCTAssertTrue(app.buttons["chatAgree"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        let agree = app.buttons["chatAgree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15))
        app.buttons.matching(identifier: "chatCandidate").firstMatch.tap()
        let amount = app.textFields["candidateActual"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        // At the end of the number.
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "9.5")
        app.buttons["candidateSave"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'chatCandidate' AND label CONTAINS '9.50'"))
            .firstMatch.waitForExistence(timeout: 5))
        agree.doubleTap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
        XCTAssertFalse(agree.exists)
        XCTAssertFalse(app.buttons["chatCandidate"].exists)
        app.tabBars.buttons["账本"].tap()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        if !rows.firstMatch.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
    }

    /// A tap while the card appears shows all of it and opens nothing.
    @MainActor
    func testATapWhileTheCardAppearsOnlyShowsTheRest() {
        let app = launch(extra: ["-stage-chat-slow-motion"])
        send("Stage22 鸡饭", in: app)
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 10))
        app.staticTexts["Stage22 鸡饭"].tap()
        app.buttons["chatWay-api"].tap()
        let records = app.buttons.matching(identifier: "chatCandidate"), agree = app.buttons["chatAgree"]
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(agree.exists, "The button comes last.")
        records.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(agree.waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["candidateSave"].waitForExistence(timeout: 1))
        XCTAssertFalse(app.descendants(matching: .any)["chatPosted"].exists)
        attach(app, "shown at once")
        // The next tap is an ordinary one.
        records.firstMatch.tap()
        XCTAssertTrue(app.buttons["candidateCancelEdit"].waitForExistence(timeout: 5))
        app.buttons["candidateCancelEdit"].tap()
        // Another entry and back, and a restart: nothing plays again.
        app.tabBars.buttons["账户"].tap()
        app.tabBars.buttons["记录"].tap()
        XCTAssertTrue(agree.waitForExistence(timeout: 2))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 15))
        XCTAssertTrue(agree.exists)
    }

    /// Results that come while reading older notes leave the screen where it is.
    @MainActor
    func testResultsDoNotPullDownWhoIsReadingOlderNotes() {
        let app = launch(environment: ["STAGE_CHAT_OLD_NOTES": "30", "STAGE22_DELAY_SECONDS": "9"])
        send("Stage22 鸡饭", in: app)
        transcribe(app)
        XCTAssertTrue(app.descendants(matching: .any)["chatTranscribing"].waitForExistence(timeout: 5))
        app.swipeDown()
        Thread.sleep(forTimeInterval: 1.5)
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '旧记录 '")).allElementsBoundByIndex
        guard let row = rows.first(where: { $0.frame.minY > 200 && $0.frame.minY < 600 }) else { return XCTFail("No note on screen.") }
        let label = row.label, place = row.frame.minY
        XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(app.staticTexts[label].frame.minY, place, accuracy: 2)
        attach(app, "still reading")
    }

    /// Languages with Traditional Chinese first drew "，" in the middle.
    @MainActor
    func testLooksInOtherSettings() {
        defer { XCUIDevice.shared.appearance = .light }
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, languages, extra) in [("traditional first", "(zh-Hant-HK, zh-Hans)", [String]()), ("english", "(en)", []),
                                         ("largest", "(zh-Hans)", largest)] {
            XCUIDevice.shared.appearance = name == "english" ? .light : .dark
            let app = launch(still: true, extra: extra, languages: languages)
            send("午饭，奶茶", in: app)
            transcribe(app)
            XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 0.7)
            attach(app, name + " card")
            let agree = app.buttons["chatAgree"]
            for _ in 0..<3 where !agree.isHittable { app.swipeUp() }
            attach(app, name + " card end")
            agree.tap()
            XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.7)
            attach(app, name + " posted")
            app.terminate()
        }
    }

    /// Leaving while the card appears: all of it is there on return.
    @MainActor
    func testLeavingWhileTheCardAppearsShowsAllOfItOnReturn() {
        let app = launch(extra: ["-stage-chat-slow-motion"])
        send("Stage22 鸡饭", in: app)
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 10))
        app.staticTexts["Stage22 鸡饭"].tap()
        app.buttons["chatWay-api"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "chatCandidate").firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["chatAgree"].exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["chatAgree"].waitForExistence(timeout: 2))
    }
}
