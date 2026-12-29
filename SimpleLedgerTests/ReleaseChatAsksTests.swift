import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版阶段 4：在聊天里问交通费和实际扣款、选择多条、代付和取现怎么说。
@MainActor
final class ReleaseChatAsksTests {
    private let store: ModelContainer
    private let transport: TransportReminder
    private var chat: ChatController
    private let context: ModelContext

    init() throws {
        store = try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                                   cloudKitDatabase: .none))
        context = ModelContext(store)
        let defaults = try #require(UserDefaults(suiteName: "chat-asks-\(UUID())"))
        transport = TransportReminder(store: TransportReminderStore(defaults: defaults), center: TestTransportReminderCenter())
        chat = ChatController(hasKey: { true }, transport: transport)
    }

    @discardableResult
    private func account(_ name: String, _ type: SGDAccountType, balance: Int64 = 1_000) throws -> UUID {
        let account = SGDAccount(name: name, type: type, initialBalanceCents: balance, currencyCode: "SGD")
        context.insert(account)
        try context.save()
        return account.id
    }

    private func day(_ back: Int) -> Date { TransportFareDays.offset(-back, from: LedgerClock.today) }

    /// Asked for the last `days` whole days.
    private func remind(days: Int, account: UUID?) throws {
        var state = TransportReminderState()
        state.isEnabled = true
        state.hour = 23
        state.minute = 59
        state.accountID = account
        state.startDay = TransportFareDays.key(day(days))
        let suite = try #require(UserDefaults(suiteName: "chat-asks-\(UUID())"))
        let saved = TransportReminderStore(defaults: suite)
        saved.save(state)
        chat = ChatController(hasKey: { true }, transport: TransportReminder(store: saved, center: TestTransportReminderCenter()))
        chat.load(in: store)
    }

    private var fare: ChatQuestion? { chat.timeline.fare }
    private func type(_ text: String) { chat.recorder.input = text; chat.send(in: store) }
    private func ledger() throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }
    private func note(_ text: String, status: RawEntryStatus = .notTranscribed) throws -> UUID {
        let entry = RawEntry(originalText: text, status: status)
        context.insert(entry)
        try context.save()
        return entry.id
    }

    @discardableResult
    private func pending(_ text: String, type: TransactionType = .personalExpense, actual: Int64, currency: String = "SGD",
                         movements: [ParsedAccountMovement]) throws -> ParsedTransactionCandidate {
        let source = RawEntry(originalText: text, status: .needsReview)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: LedgerClock.today, type: type, category: type == .personalExpense ? .education : nil,
            transactionDescription: text, actualAmountCents: actual, amountBasis: .sgd, paymentMethod: .sgdAccount,
            movements: movements, merchantOrLocation: nil, notes: nil, sourceExcerpt: text, ambiguities: [], currency: currency,
            secondCurrency: currency == "SGD" ? nil : "SGD")
        let group = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: [candidate], ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: group))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: group.id, sourceRawEntryID: source.id, position: 0))
        try context.save()
        chat.load(in: store)
        return candidate
    }

    // MARK: Transport

    @Test func daysAreAskedOneAtATimeAndOnlyTheAskedDayGetsTheFare() async throws {
        let card = try account("交通卡", .transportCard)
        try remind(days: 2, account: card)
        #expect(fare?.key.detail == TransportFareDays.key(day(2)) && fare?.amountCurrency == "SGD")
        #expect(chat.talk.count == 1)
        chat.load(in: store)
        #expect(chat.talk.count == 1, "Asked once, not at every load.")

        type("3.2")
        let saved = try #require(try ledger().first)
        #expect(saved.transactionDate == day(2) && saved.actualAmountCents == -320 && saved.category == .transport)
        #expect(chat.recorder.input.isEmpty && chat.timeline.noteIDs.isEmpty, "The number is an answer, not a new note.")
        #expect(fare?.key.detail == TransportFareDays.key(day(1)))

        let question = try #require(fare)
        chat.choose(try #require(question.options.first { $0.answer == .noRide }), for: question, in: store)
        for _ in 0..<200 where fare != nil { try await Task.sleep(for: .milliseconds(10)) }
        let count = try ledger().count
        #expect(fare == nil && count == 1)
        // The answered question is kept as words.
        #expect(chat.talk.contains { if case .reply = $0.kind { true } else { false } })
    }

    @Test func aFareThatDoesNotFitTheCardSavesNothingAndOffersThePage() throws {
        let card = try account("交通卡", .transportCard, balance: 100)
        try remind(days: 1, account: card)
        type("3.2")
        #expect(try ledger().isEmpty)
        #expect(chat.recorder.input == "3.2" && chat.questionHint != nil)
        let question = try #require(fare)
        chat.choose(try #require(question.options.first { $0.answer == .fillIn }), for: question, in: store)
        #expect(chat.fareEntry?.day == day(1))
    }

    @Test func aSentenceIsStillANoteWhileTheFareIsAsked() throws {
        let card = try account("交通卡", .transportCard)
        try remind(days: 1, account: card)
        type("午饭 5.8 DBS")
        #expect(chat.timeline.noteIDs.count == 1)
        #expect(try ledger().isEmpty)
        // A number is no longer clearly meant for the older question.
        #expect(chat.typedQuestion == nil && fare != nil)
        chat.reply(to: try #require(fare))
        type("1.9")
        #expect(try ledger().map(\.actualAmountCents) == [-190] && chat.timeline.noteIDs.count == 1)
    }

    @Test func aFareRecordedElsewhereOrTheReminderOffStopsTheQuestion() async throws {
        let card = try account("交通卡", .transportCard)
        try remind(days: 1, account: card)
        #expect(fare != nil)
        try TransportFareSaver.save(id: UUID(), day: day(1), text: "2", accountID: card, in: store)
        chat.load(in: store)
        #expect(fare == nil && chat.talk.isEmpty)
        try remind(days: 2, account: card)
        #expect(fare != nil)
        await chat.transport.setEnabled(false, in: store)
        chat.load(in: store)
        #expect(fare == nil && chat.talk.isEmpty)
    }

    // MARK: Actual charge

    @Test func theChargeIsAskedAfterAgreeingAndFillsThatRecordOnly() throws {
        let dbs = try account("DBS", .bank, balance: 100_000)
        try pending("参考书", actual: -4_500, currency: "CNY", movements: [.init(accountID: dbs, deltaCents: nil)])
        chat.agree(in: store)
        let saved = try #require(try ledger().first)
        #expect(saved.isAwaitingAmount)
        let question = try #require(chat.question)
        #expect(question.key.topic == .charge && question.key.sourceID == saved.id && question.amountCurrency == "SGD")
        #expect(question.text.contains("CNY 45.00") && question.text.contains("DBS"))
        type("0")
        #expect(chat.question != nil && chat.questionHint != nil)
        #expect(try ledger().first?.isAwaitingAmount == true)
        type("8.52")
        let filled = try #require(try ledger().first)
        #expect(!filled.isAwaitingAmount && filled.actualAmountCents == -4_500)
        #expect(try FinancialLedgerReader.load(in: store).balances[dbs] == 100_000 - 852)
        #expect(chat.question == nil && chat.recorder.input.isEmpty)
    }

    @Test func notKnowingLeavesItOpenAndItCanBeAnsweredLater() throws {
        let dbs = try account("DBS", .bank, balance: 100_000)
        try pending("参考书", actual: -4_500, currency: "CNY", movements: [.init(accountID: dbs, deltaCents: nil)])
        chat.agree(in: store)
        let question = try #require(chat.question)
        chat.choose(try #require(question.options.first), for: question, in: store)
        #expect(chat.question == nil)
        #expect(try ledger().first?.isAwaitingAmount == true)
        // Not brought up again after a restart, but still answerable.
        let again = ChatController(hasKey: { true }, transport: transport)
        again.load(in: store)
        #expect(again.question == nil)
        chat.reply(to: try #require(chat.chargeQuestion(question.key.sourceID)))
        type("8.52")
        #expect(try ledger().first?.isAwaitingAmount == false)
        #expect(chat.chargeQuestion(question.key.sourceID) == nil)
    }

    /// Without an account for the fare only the choices are left, so their names count.
    @Test func typingNoRideLeavesTheInputAtOnce() async throws {
        try remind(days: 1, account: nil)
        type("没坐车")
        #expect(chat.recorder.input.isEmpty && chat.timeline.noteIDs.isEmpty)
        chat.recorder.input = "鸡饭"
        for _ in 0..<200 where fare != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fare == nil && chat.recorder.input == "鸡饭")
    }

    // MARK: 选择多条

    @Test func onlyTheTickedNotesAreAskedAbout() throws {
        let first = try note("一"), second = try note("二"), third = try note("三")
        chat.load(in: store)
        chat.startSelecting()
        #expect(chat.selection == [])
        chat.toggle(first); chat.toggle(second); chat.toggle(second)
        #expect(chat.selection == [first])
        chat.selectAll()
        #expect(chat.selection == [first, second, third])
        chat.toggle(third)
        chat.askHowToTranscribe()
        #expect(chat.selection == nil)
        #expect(Set(chat.talk.last?.noteIDs ?? []) == [first, second])
    }

    // MARK: Words

    @Test func paidForOthersAndCashWithdrawalsSayWhatHappens() {
        typealias Change = ChatMovementText.Change
        let down = Change(account: "DBS", cents: -1_200, currency: "SGD")
        #expect(ChatMovementText.lines([down], type: .nonPersonalPayment, actual: 0) == ["不算你的支出，DBS 减少 SGD 12.00"])
        #expect(ChatMovementText.lines([down], type: .personalExpense, actual: -950) == ["DBS 减少 SGD 12.00"])
        let cash = Change(account: "现金", cents: 1_200, currency: "SGD")
        #expect(ChatMovementText.lines([down, cash], type: .internalTransfer, actual: 0) == ["DBS 减少，现金 增加，不算支出"])
        let yuan = Change(account: "支付宝", cents: 6_400, currency: "CNY")
        #expect(ChatMovementText.lines([down, yuan], type: .internalTransfer, actual: 0)
            == ["DBS 减少 SGD 12.00，支付宝 增加 CNY 64.00，不算支出"])
        #expect(ChatMovementText.lines([.init(account: "DBS", cents: nil, currency: "SGD")], type: .personalExpense, actual: -4_500)
            == ["DBS 的金额未补充"])
    }
}
