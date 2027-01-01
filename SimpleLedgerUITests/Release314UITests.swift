import XCTest

/// v3.14 聊天界面：滑动回复、待补充的消费、可折叠的更新日志。
final class Release314UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.appearance = .light }
    }

    @MainActor
    private func launch(tab: String? = nil, extra: [String] = [], english: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage22-transcription-test",
                               "-stage-beta-interface", "-stage-chat-no-motion"]
            + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"]
                       : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"]) + extra
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        if let tab {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 15))
            app.tabBars.buttons[tab].tap()
        }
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
    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    // MARK: Swipe to reply

    @MainActor
    private func send(_ text: String, in app: XCUIApplication) {
        let input = any("chatInput", app)
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText(text)
        app.buttons["chatSend"].tap()
        XCTAssertTrue(bubble(text, app).waitForExistence(timeout: 5))
    }

    @MainActor
    private func bubble(_ text: String, _ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'chatBubble' AND label == %@", text)).firstMatch
    }

    /// Waits until nothing moves any more.
    @MainActor
    private func settledFrame(_ element: XCUIElement) -> CGRect {
        var last = CGRect.null
        for _ in 0..<20 where element.frame != last {
            last = element.frame
            Thread.sleep(forTimeInterval: 0.5)
        }
        return last
    }

    @MainActor
    private func swipe(_ element: XCUIElement, by x: CGFloat, y: CGFloat = 0) {
        // To the right from the bubble's left edge, which is outside its text.
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: x > 0 ? 0 : 0.5, dy: 0.5))
            .withOffset(CGVector(dx: x > 0 ? -12 : 0, dy: 0))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)),
                    withVelocity: .default, thenHoldForDuration: 0.1)
    }

    @MainActor
    func testSwipingEitherWayRepliesLikeTheMenu() {
        let app = launch()
        send("one 5", in: app)
        send("two 6", in: app)
        let first = bubble("one 5", app), second = bubble("two 6", app)
        let composing = any("chatComposing", app)
        // To the right a short sentence has only the room up to the edge: start on its left part.
        for distance in [CGFloat(-110), 84] {
            _ = settledFrame(first)
            swipe(first, by: distance)
            XCTAssertTrue(composing.waitForExistence(timeout: 5), "\(distance)")
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            attach(app, "swiped \(distance)")
            app.buttons["chatStopComposing"].tap()
            XCTAssertTrue(composing.waitForNonExistence(timeout: 5))
        }
        // Too short: everything is where it was.
        let places = [settledFrame(first), settledFrame(second)]
        swipe(first, by: -35)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(composing.exists)
        XCTAssertEqual([first.frame, second.frame], places)

        // From the empty space beside it.
        let space = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 120, dy: first.frame.midY))
        space.press(forDuration: 0.02, thenDragTo: space.withOffset(CGVector(dx: 110, dy: 0)),
                    withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(composing.waitForExistence(timeout: 5))
        any("chatInput", app).typeText("at school")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts["chatQuote"].waitForExistence(timeout: 5))

        // The long press still opens its menu, and ticking has no swipe.
        _ = settledFrame(second)
        second.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["chatMenu-select"].waitForExistence(timeout: 5))
        app.buttons["chatMenu-select"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "chatTick").firstMatch.waitForExistence(timeout: 5))
        _ = settledFrame(second)
        swipe(second, by: -110)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(composing.exists)
        XCTAssertTrue(app.buttons["chatSelectDone"].exists)
    }

    @MainActor
    func testSwipingTheQuestionAnswersItAndTheCardStays() {
        let app = launch()
        send("Stage22 缺金额", in: app)
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 5))
        app.buttons["chatWay-api"].tap()
        let question = app.staticTexts["chatQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        _ = settledFrame(question)
        swipe(question, by: 110)
        XCTAssertTrue(any("chatComposing", app).waitForExistence(timeout: 5))
        attach(app, "answering")
        any("chatInput", app).typeText("48")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts["48"].waitForExistence(timeout: 5))

        // 简记's words that have no 回复 in a menu do not reply either.
        let words = app.staticTexts.matching(identifier: "chatWords").firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        _ = settledFrame(words)
        swipe(words, by: 110)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(any("chatComposing", app).exists)
    }

    /// Dragging up and down on a message scrolls and never replies.
    @MainActor
    func testDraggingAMessageUpAndDownScrolls() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage-beta-interface", "-stage-chat-no-motion",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"]
        app.launchEnvironment = ["STAGE14_STORE_ID": UUID().uuidString, "STAGE_CHAT_OLD_NOTES": "30"]
        app.launch()
        let note = bubble("旧记录 29", app)
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        let before = settledFrame(note)
        swipe(note, by: 20, y: 160)
        XCTAssertGreaterThan(settledFrame(note).minY, before.minY + 60)
        XCTAssertFalse(any("chatComposing", app).exists)
    }

    // MARK: 更新日志

    @MainActor
    func testChangelogFoldsItsVersions() {
        for (english, dark) in [(false, false), (true, true)] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            let app = launch(english: english)
            XCTAssertTrue(app.tabBars.buttons.element(boundBy: 3).waitForExistence(timeout: 15))
            app.tabBars.buttons.element(boundBy: 3).tap()
            let link = app.buttons["changelogLink"]
            for _ in 0..<8 where !link.exists || !link.isHittable { app.swipeUp() }
            link.tap()
            let newest = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'changelogVersion-'")).element(boundBy: 0)
            let second = app.buttons["changelogVersion-3.13"]
            XCTAssertTrue(newest.waitForExistence(timeout: 5))
            XCTAssertEqual(newest.value as? String, english ? "Expanded" : "已展开")
            attach(app, "changelog \(english ? "en dark" : "zh light")")
            newest.tap()
            XCTAssertEqual(newest.value as? String, english ? "Collapsed" : "已折叠")
            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertEqual(second.value as? String, english ? "Collapsed" : "已折叠")
            second.tap()
            XCTAssertEqual(second.value as? String, english ? "Expanded" : "已展开")
            attach(app, "changelog second \(english ? "en dark" : "zh light")")
            app.terminate()
        }
    }

    // MARK: 默认聊天界面

    @MainActor
    func testTheChatIsTheDefaultAndClassicSaysItIsNoLongerUpdated() {
        for english in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage-default-interface"]
                + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"]
                           : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"])
            app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
            app.launch()
            XCTAssertTrue(any("chatInput", app).waitForExistence(timeout: 15))
            app.tabBars.buttons.element(boundBy: 3).tap()
            let classic = app.buttons["interface-classic"], chat = app.buttons["interface-beta"]
            XCTAssertTrue(classic.waitForExistence(timeout: 5))
            XCTAssertTrue(chat.isSelected)
            XCTAssertEqual(chat.label, english ? "Chat" : "聊天界面")
            XCTAssertEqual(classic.label, english ? "Classic (no updates after v3.14)" : "经典版（v3.14 之后不再更新）")
            attach(app, english ? "interface en" : "interface zh")
            app.terminate()
        }
    }
}
