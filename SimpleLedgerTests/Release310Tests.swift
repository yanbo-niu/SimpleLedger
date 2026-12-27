import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import SimpleLedger

/// 3.10（用户 2026-12-26 批准）：交通费提醒的漏记判断、金额识别、保存和通知。
@MainActor
struct Release310Tests {
    private final class Clock { var value: Date; init(_ value: Date) { self.value = value } }

    @MainActor
    private struct World {
        let container: ModelContainer
        let clock: Clock
        let center = TestTransportReminderCenter()
        let store: TransportReminderStore
        let reminder: TransportReminder
        let card: UUID

        init(now: String, balance: Int64 = 10_000) throws {
            container = try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema,
                isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            let context = ModelContext(container)
            let account = SGDAccount(name: "交通卡", type: .transportCard, initialBalanceCents: balance, currencyCode: "SGD")
            context.insert(account)
            try context.save()
            card = account.id
            let clock = Clock(wall(now))
            self.clock = clock
            store = TransportReminderStore(defaults: UserDefaults(suiteName: "Release310.\(UUID().uuidString)")!)
            reminder = TransportReminder(store: store, center: center, now: { clock.value })
        }

        func turnOn() async { await reminder.setEnabled(true, in: container) }

        func records() throws -> [LedgerTransaction] {
            try ModelContext(container).fetch(LedgerTransaction.ledgerFetchDescriptor)
        }

        @discardableResult
        func addFare(_ day: String, category: TransactionCategory = .transport) throws -> UUID {
            var draft = ManualTransactionDraft()
            draft.date = TransportFareDays.day(day)!
            draft.category = category
            draft.currency = "SGD"
            draft.amountText = "1"
            draft.description = "记录"
            return try ManualTransactionSaver().save(draft, in: container)!
        }

        func reply(_ day: String, _ action: TransportReminderReply.Action, id: String = "a") async {
            await reminder.handle(TransportReminderReply(day: day, action: action, id: id), open: { container })
            await reminder.refresh(in: container)
        }

        func missing() throws -> [String] {
            TransportFareDays.missing(reminder.state,
                recorded: try TransportFareDays.recorded(from: wall("2026-12-01 00:00"), in: container),
                now: clock.value).map(TransportFareDays.key)
        }
    }

    // MARK: Amounts

    @Test(arguments: [("3.2", 320), ("3.20", 320), ("3,2", 320), ("３．２", 320), ("３，２０", 320), (" 3.2 ", 320),
                      ("SGD 3.2", 320), ("3.2sgd", 320), ("S$3.2", 320), ("3.2新币", 320), ("Ｓ＄３", 300), ("12", 1200),
                      ("3。2", 320)])
    func readsAmounts(text: String, cents: Int) throws {
        #expect(try TransportFareAmount.cents(from: text, currency: "SGD") == Int64(cents))
    }

    @Test(arguments: ["", "  ", "0", "0.00", "-3.2", "+3", "3.256", "3,200", "1,234.50", "3.2.1", "abc", "3.2块", "$3.2",
                      "3.2 JPY", "US$3.2", "SGD", "3 4", "1e3", "٣", "99999999999999999999"])
    func refusesAnythingElse(text: String) {
        #expect(throws: ManualTransactionError.self) { try TransportFareAmount.cents(from: text, currency: "SGD") }
    }

    @Test func acceptsEachCurrencysOwnWordsOnly() throws {
        for currency in CurrencyTable.all {
            for word in currency.aiNames + [currency.symbol, currency.code] {
                #expect(try TransportFareAmount.cents(from: "\(word) 3.2", currency: currency.code) == 320, "\(word)")
                #expect(try TransportFareAmount.cents(from: "3.2\(word)", currency: currency.code) == 320, "\(word)")
            }
        }
    }

    // MARK: Replies

    @Test func aReplySavesAnOrdinaryExpenseOnTheAskedDay() async throws {
        let world = try World(now: "2026-12-26 21:00")
        await world.turnOn()
        #expect(world.reminder.state.accountID == world.card)
        // Answered at 00:30 the next day.
        world.clock.value = wall("2026-12-27 00:30")
        await world.reply("2026-12-26", .amount("3,2"))
        let record = try #require(try world.records().first)
        #expect(TransportFareDays.key(record.transactionDate) == "2026-12-26")
        #expect(record.actualAmountCents == -320 && record.currencyCode == "SGD")
        #expect(record.category == .transport && record.type == .personalExpense)
        #expect(record.transactionDescription == String(localized: "交通费"))
        #expect(record.rawEntrySource == nil && FinancialLedgerReader.isApproved(record))
        #expect(try FinancialLedgerReader.load(in: world.container).balances[world.card] == 9_680)
        #expect(world.center.followUps.isEmpty && world.reminder.state.unsavedReplies.isEmpty)
    }

    @Test func theSameReplyTwiceSavesOnce() async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        await world.reply("2026-12-26", .amount("3.2"))
        await world.reply("2026-12-26", .amount("3.2"))
        #expect(try world.records().count == 1)
        #expect(world.center.followUps.isEmpty)
        // The app was killed after saving, before the reply was noted.
        var state = world.store.load()
        state.handledReplies = []
        world.store.save(state)
        let restarted = TransportReminder(store: world.store, center: world.center, now: { world.clock.value })
        await restarted.handle(TransportReminderReply(day: "2026-12-26", action: .amount("3.2"), id: "a"),
                               open: { world.container })
        #expect(try world.records().count == 1)
        #expect(world.center.followUps.isEmpty)
        // Deleting the record does not let the old reply bring it back.
        _ = try TransactionEditor().delete(id: try world.records()[0].id, in: world.container)
        await world.reply("2026-12-26", .amount("3.2"))
        #expect(try world.records().isEmpty)
    }

    @Test(arguments: ["", "0", "-1", "abc", "3.256"])
    func badInputIsAnnouncedAndKept(text: String) async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        await world.reply("2026-12-26", .amount(text))
        #expect(try world.records().isEmpty)
        #expect(world.center.followUps.count == 1)
        #expect(text.isEmpty || world.center.followUps[0].body.contains(text))
        #expect(world.reminder.state.unsavedReplies["2026-12-26"] == text)
        #expect(world.center.delivered.contains("simpleledger.transportfollowup.2026-12-26"))
    }

    @Test func insufficientBalanceSavesNothingAndPrefillsTheEntry() async throws {
        let world = try World(now: "2026-12-26 22:05", balance: 100)
        await world.turnOn()
        await world.reply("2026-12-26", .amount("3.2"))
        #expect(try world.records().isEmpty)
        #expect(world.center.followUps.first?.body.contains("3.2") == true)
        #expect(world.center.followUps.first?.body.contains("交通卡") == true)
        await world.reply("2026-12-26", .open)
        let entry = try #require(world.reminder.entry)
        let prefill = world.reminder.prefill(for: entry, in: world.container)
        #expect(prefill.amountText == "3.20" && prefill.accountID == world.card)
        #expect(TransportFareDays.key(entry.day) == "2026-12-26" && entry.typed == "3.2")
        world.reminder.entrySaved(entry, savedDay: entry.day)
        #expect(world.reminder.state.unsavedReplies.isEmpty)
    }

    @Test func aMissingOrDeletedAccountSavesNothing() async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        await world.reminder.setAccount(nil, in: world.container)
        #expect(world.center.requests.isEmpty)
        await world.reply("2026-12-26", .amount("3.2"), id: "none")
        await world.reminder.setAccount(world.card, in: world.container)
        try AccountSaver().delete(groupID: world.card, in: world.container)
        await world.reply("2026-12-26", .amount("3.2"), id: "deleted")
        #expect(try world.records().isEmpty)
        #expect(world.center.followUps.count == 2)
        #expect(world.center.followUps[0].body.contains(TransportFareError.noAccount.localizedDescription))
        #expect(world.center.followUps[1].body.contains(TransportFareError.accountUnavailable.localizedDescription))
        #expect(world.center.requests.isEmpty)
    }

    @Test func aDayThatAlreadyHasAFareIsNotDoubled() async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        try world.addFare("2026-12-26")
        await world.reply("2026-12-26", .amount("3.2"))
        #expect(try world.records().count == 1)
        #expect(world.center.followUps.count == 1)
        #expect(world.reminder.state.unsavedReplies["2026-12-26"] == "3.2")
    }

    @Test func anUnavailableStoreKeepsTheAmount() async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        await world.reminder.handle(TransportReminderReply(day: "2026-12-26", action: .amount("3.2"), id: "x"),
                                    open: { throw TransportFareError.notReady })
        #expect(world.center.followUps.count == 1)
        #expect(world.store.load().unsavedReplies["2026-12-26"] == "3.2")
    }

    // MARK: Missing days and schedule

    @Test func fourteenDaysAreScheduledAndSettledDaysLeaveTheSchedule() async throws {
        let world = try World(now: "2026-12-26 21:00")
        await world.turnOn()
        #expect(world.center.requests.count == 14)
        let first = try #require(world.center.requests["simpleledger.transport.2026-12-26"])
        #expect(first.fireDate == wall("2026-12-26 22:00") && first.body.contains("交通卡") && first.body.contains("SGD"))
        // Nothing changed: nothing is scheduled again.
        let additions = world.center.additions
        await world.reminder.refresh(in: world.container)
        #expect(world.center.additions == additions)
        // Another category does not count; a transport record does, until deleted.
        try world.addFare("2026-12-26", category: .meal)
        await world.reminder.refresh(in: world.container)
        #expect(world.center.requests.count == 14)
        let id = try world.addFare("2026-12-26")
        world.center.delivered = ["simpleledger.transport.2026-12-26", "simpleledger.daily.2026-12-26"]
        await world.reminder.refresh(in: world.container)
        #expect(world.center.requests["simpleledger.transport.2026-12-26"] == nil)
        #expect(world.center.delivered == ["simpleledger.daily.2026-12-26"])
        #expect(!world.reminder.shouldPresent(day: "2026-12-26", in: world.container))
        _ = try TransactionEditor().delete(id: id, in: world.container)
        await world.reminder.refresh(in: world.container)
        #expect(world.center.requests.count == 14)
        // Moving the record to another day moves the gap too.
        try world.addFare("2026-12-27")
        await world.reminder.refresh(in: world.container)
        #expect(world.center.requests["simpleledger.transport.2026-12-26"] != nil)
        #expect(world.center.requests["simpleledger.transport.2026-12-27"] == nil)
        // 今天没坐车.
        await world.reply("2026-12-26", .skip)
        #expect(world.center.requests["simpleledger.transport.2026-12-26"] == nil)
        #expect(try world.records().count == 2)
    }

    @Test func missingDaysGoBackThreeDaysOldestFirst() async throws {
        let world = try World(now: "2026-12-20 12:00")
        await world.turnOn()
        #expect(try world.missing().isEmpty)
        world.clock.value = wall("2026-12-20 22:00")
        #expect(try world.missing() == ["2026-12-20"])
        world.clock.value = wall("2026-12-21 08:00")
        #expect(try world.missing() == ["2026-12-20"])
        world.clock.value = wall("2026-12-26 21:59")
        #expect(try world.missing() == ["2026-12-23", "2026-12-24", "2026-12-25"])
        world.clock.value = wall("2026-12-26 22:00")
        #expect(try world.missing() == ["2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26"])
        let id = try world.addFare("2026-12-24")
        await world.reply("2026-12-23", .skip)
        #expect(try world.missing() == ["2026-12-25", "2026-12-26"])
        _ = try TransactionEditor().delete(id: id, in: world.container)
        #expect(try world.missing() == ["2026-12-24", "2026-12-25", "2026-12-26"])
        // Off, then on again: earlier days are not asked about.
        await world.reminder.setEnabled(false, in: world.container)
        #expect(try world.missing().isEmpty)
        #expect(world.center.requests.isEmpty)
        await world.turnOn()
        #expect(try world.missing() == ["2026-12-26"])
    }

    @Test func theHomeCardAsksAboutOneDayAtATime() async throws {
        let world = try World(now: "2026-12-23 12:00")
        await world.turnOn()
        #expect(world.reminder.missingDays.isEmpty)
        world.clock.value = wall("2026-12-25 12:00")
        await world.reminder.refresh(in: world.container)
        #expect(world.reminder.missingDays.map(TransportFareDays.key) == ["2026-12-23", "2026-12-24"])
        // 没坐车 in the app settles the day without a record.
        await world.reminder.skip(wall("2026-12-23 00:00"), in: world.container)
        #expect(world.reminder.missingDays.map(TransportFareDays.key) == ["2026-12-24"])
        #expect(try world.records().isEmpty)
        // Saving settles the day; deleting the record asks again.
        world.reminder.openEntry(for: world.reminder.missingDays[0])
        let entry = try #require(world.reminder.entry)
        try TransportFareSaver.save(id: UUID(), day: entry.day, text: "3.2", accountID: world.card, in: world.container)
        world.reminder.entrySaved(entry, savedDay: entry.day)
        await world.reminder.refresh(in: world.container)
        #expect(world.reminder.missingDays.isEmpty)
        _ = try TransactionEditor().delete(id: try world.records()[0].id, in: world.container)
        await world.reminder.refresh(in: world.container)
        #expect(world.reminder.missingDays.count == 1)
        await world.reminder.setEnabled(false, in: world.container)
        #expect(world.reminder.missingDays.isEmpty)
    }

    @Test func todaysCardAppearsWhenTheTimePassesWithTheAppOpen() async throws {
        let world = try World(now: "2026-12-26 21:00")
        world.clock.value = wall("2026-12-26 22:00").addingTimeInterval(-0.3)
        await world.turnOn()
        #expect(world.reminder.missingDays.isEmpty)
        world.clock.value = wall("2026-12-26 22:00")
        for _ in 0..<50 where world.reminder.missingDays.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(world.reminder.missingDays.map(TransportFareDays.key) == ["2026-12-26"])
    }

    @Test func anotherFareOnTheSameDayNeedsTheUsersYes() async throws {
        let world = try World(now: "2026-12-26 22:05")
        await world.turnOn()
        try world.addFare("2026-12-26")
        let day = wall("2026-12-26 00:00"), id = UUID()
        #expect(throws: TransportFareError.alreadyRecorded) {
            try TransportFareSaver.save(id: id, day: day, text: "3.2", accountID: world.card, in: world.container)
        }
        for _ in 0..<2 {
            try TransportFareSaver.save(id: id, day: day, text: "3.2", accountID: world.card, allowsAnother: true,
                                        in: world.container)
        }
        #expect(try world.records().count == 2)
    }

    @Test func offByDefaultAndDeniedPermissionSchedulesNothing() async throws {
        let world = try World(now: "2026-12-26 21:00")
        await world.reminder.refresh(in: world.container)
        #expect(!world.reminder.state.isEnabled && world.reminder.state.hour == 22 && world.center.requests.isEmpty)
        #expect(world.center.permissionRequests == 0)
        world.center.permission = .denied
        await world.turnOn()
        #expect(world.reminder.state.isEnabled && world.center.requests.isEmpty)
        world.clock.value = wall("2026-12-26 22:00")
        #expect(try world.missing() == ["2026-12-26"])
    }

    @Test func changingTheTimeMovesEveryReminder() async throws {
        let world = try World(now: "2026-12-26 21:00")
        await world.turnOn()
        await world.reminder.setTime(hour: 21, minute: 5, in: world.container)
        #expect(world.center.requests.count == 14)
        #expect(world.center.requests["simpleledger.transport.2026-12-26"]?.fireDate == wall("2026-12-26 21:05"))
        // Already past today: starts tomorrow, for 13 days inside the window.
        await world.reminder.setTime(hour: 20, minute: 0, in: world.container)
        #expect(world.center.requests.count == 13)
        #expect(world.center.requests["simpleledger.transport.2026-12-26"] == nil)
        #expect(world.store.load().hour == 20)
    }

    @Test func onlyAccountsWithOneClearCurrencyAreOffered() throws {
        func group(_ type: SGDAccountType, _ currencies: [String], primary: String? = nil) -> AccountGroupSnapshot {
            AccountGroupSnapshot(id: UUID(), name: "", type: type, aliases: [], primaryCurrency: primary,
                lines: currencies.map { AccountLineSnapshot(id: UUID(), currency: $0, initialBalanceCents: 0) })
        }
        #expect(TransportFareAccount.line(of: group(.bank, ["SGD", "JPY"], primary: "JPY"))?.currency == "JPY")
        #expect(TransportFareAccount.line(of: group(.cash, ["SGD"]))?.currency == "SGD")
        #expect(TransportFareAccount.line(of: group(.cash, ["SGD", "JPY"])) == nil)
        let card = group(.transportCard, ["JPY"])
        #expect(TransportFareAccount.suggested([group(.cash, ["SGD"]), card]) == card.id)
        #expect(TransportFareAccount.suggested([card, group(.transportCard, ["SGD"])]) == nil)
        #expect(TransportFareAccount.suggested([group(.cash, ["SGD"])]) == nil)
    }

    @Test func theRealRequestCarriesTheDayAndActions() throws {
        let value = TransportReminderRequest(day: "2027-01-05", fireDate: wall("2027-01-05 22:00"), title: "t", body: "b")
        let request = NativeTransportReminderCenter.request(value)
        #expect(request.content.categoryIdentifier == NativeTransportReminderCenter.category)
        #expect(TransportReminderReply.day(of: request) == "2027-01-05")
        let parts = try #require(request.trigger as? UNCalendarNotificationTrigger).dateComponents
        #expect(parts.day == 5 && parts.hour == 22 && parts.minute == 0 && parts.timeZone == nil)
    }

    // MARK: The 8:00 reminder

    @Test func theDailyReminderKeepsWorkingWithAStateSavedBefore310() throws {
        // 3.9 saved 60 reservations; that file must still be readable.
        let now = wall("2026-12-26 07:00")
        let settings = DailyNotificationSettings(isEnabled: true)
        let old = (0..<60).map { offset -> DailyNotificationReservation in
            let fire = TransportFareDays.offset(offset, from: wall("2026-12-26 08:00"))
            return DailyNotificationReservation(id: DailyNotificationPlan.dayID(fire), fireDate: fire)
        }
        let state = DailyNotificationState(settings: settings, blockedThrough: wall("2026-12-25 00:00"), reservations: old)
        #expect(state.isValid)
        let plan = try DailyNotificationPlan.make(state: state, settings: settings, permitted: true,
            pending: old.map { .init(id: $0.id, fireDate: $0.fireDate, isCurrentGenericRequest: true) },
            deliveredIDs: [], now: now)
        #expect(plan.requests == Array(old.prefix(45)))
        #expect(Set(plan.removeIDs) == Set(old.suffix(15).map(\.id)))
        #expect(DailyNotificationPlan.horizon + TransportReminderPlan.horizon < 64)
        #expect(plan.requests.allSatisfy { !$0.id.hasPrefix(TransportReminderPlan.prefix) })
    }
}

/// Phone wall-clock text to its stored form.
@MainActor
private func wall(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text.replacingOccurrences(of: " ", with: "T") + ":00+08:00")!
}
