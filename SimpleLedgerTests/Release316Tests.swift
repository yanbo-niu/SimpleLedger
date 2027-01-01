import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.16：没写币种、账户里又没有所在地的币种时，先问再记。
@MainActor
@Suite(.serialized)
final class Release316Tests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Missing-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }
    private var store: ModelContainer!
    private var dbs: AccountGroupSnapshot!
    private var wechat: AccountGroupSnapshot!
    private var cash: AccountGroupSnapshot!

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
        dbs = try account("DBS", .bank, "SGD")
        wechat = try account("微信", .other, "CNY")
        cash = try account("现金", .cash, "SGD")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func account(_ name: String, _ type: SGDAccountType, _ currency: String) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currency) }
        draft.setBalanceText("1000", for: draft.lines[0].id)
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func day(_ text: String) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return LedgerTransaction.transactionCalendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
    }

    private func records() throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        defer { withExtendedLifetime(context) {} }
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    private func note(_ text: String) throws -> RawEntry {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: day("2026-11-28").addingTimeInterval(36_000))
        context.insert(entry)
        try context.save()
        return entry
    }

    private func importing(_ text: String, _ cells: [OtherAICSVColumn: String]) throws -> (OtherAIImport.Result, UUID) {
        let id = try note(text).id
        var cells = cells
        cells[.sourceID] = OtherAINoteID.make(for: id, text: text, among: [id])
        let row = OtherAICSVColumn.allCases.map { "\"\(cells[$0] ?? "")\"" }.joined(separator: ",")
        guard case .done(let result) = try OtherAIImport.run(OtherAICSVColumn.header + "\n" + row, in: store) else {
            Issue.record("not read")
            return (.init(), id)
        }
        return (result, id)
    }


    private func loaded(_ id: UUID) -> ChatController {
        let chat = ChatController()
        chat.load(in: store)
        return chat
    }

    private func answer(_ answer: ChatQuestion.Answer, _ chat: ChatController) throws {
        let question = try #require(chat.question)
        chat.choose(try #require(question.options.first { $0.answer == answer }), for: question, in: store)
        #expect(chat.review.errorMessage == nil)
    }

    private func income(_ text: String, account: String = "微信", currency: String = "") throws -> ChatController {
        loaded(try importing(text, [.type: "income", .amount: "20", .currency: currency, .category: "其他收入",
                                    .account: account, .content: "小明给的"]).1)
    }

    @Test(arguments: [("CNY", "CNY"), ("SGD", "SGD")]) func wechatMoneyIsAskedFirst(_ chosen: String, _ recorded: String) throws {
        let chat = try income("小明微信给了我20")
        #expect(chat.question?.key.topic == .currency && chat.agreeable.isEmpty)
        try answer(.currency(chosen), chat)
        #expect(chat.question == nil && chat.agreeable.count == 1)
        chat.agree(in: store)
        let record = try #require(try records().first)
        #expect(record.currencyCode == recorded && record.actualAmountCents == 2_000)
        // 新币 into an account of 人民币 waits for what really arrived.
        #expect(record.isAwaitingAmount == (chosen == "SGD"))
        let balance = try FinancialLedgerReader.load(in: store).balances[wechat.lines[0].id]
        #expect(balance == (chosen == "CNY" ? 102_000 : 100_000))
    }

    @Test(arguments: [("小明微信给了我20人民币", "微信", "CNY"), ("小明微信给了我20新币", "微信", "SGD"),
                      ("小明给了我20 DBS", "DBS", ""), ("小明给了我20 现金", "现金", "")])
    func clearNotesAreNotAsked(_ text: String, _ account: String, _ currency: String) throws {
        let chat = try income(text, account: account, currency: currency)
        #expect(chat.question == nil && chat.agreeable.count == 1)
    }

    @Test func aCurrencyOnlyTheAIWroteIsAskedToo() throws {
        #expect(try income("小明微信给了我20", currency: "SGD").question?.key.topic == .currency)
    }

    @Test func aPurchaseIsAskedUnlessTheChargeIsWritten() throws {
        let plain = try importing("午饭30 微信付的", [.type: "expense", .amount: "30", .category: "正餐", .account: "微信", .content: "午饭"])
        let chat = loaded(plain.1)
        #expect(chat.question?.key.topic == .currency)
        try answer(.currency("CNY"), chat)
        chat.agree(in: store)
        #expect(try records().first?.currencyCode == "CNY")
        #expect(try FinancialLedgerReader.load(in: store).balances[wechat.lines[0].id] == 97_000)
        let both = try importing("午饭8，微信付了41.33人民币", [.type: "expense", .amount: "8", .category: "正餐", .account: "微信",
                                                     .toAmount: "41.33", .toCurrency: "CNY", .content: "午饭"])
        #expect(loaded(both.1).question == nil)
    }

    /// The account is only known from the answer: the currency is asked after it.
    @Test func theAccountChosenInTheChatIsCheckedToo() throws {
        let chat = try income("小明给了我20", account: "")
        #expect(chat.question?.key.topic == .account)
        try answer(.account(wechat.id), chat)
        #expect(chat.question?.key.topic == .currency)
        try answer(.currency("CNY"), chat)
        #expect(chat.question == nil && chat.agreeable.count == 1)
        chat.agree(in: store)
        #expect(try records().first?.currencyCode == "CNY")
        let second = try income("小红给了我20", account: "")
        try answer(.account(dbs.id), second)
        #expect(second.question == nil)
    }

    @Test func moneyPaidBackIsAskedToo() throws {
        let (_, id) = try importing("小明微信还了我20", [.type: "fund_in", .amount: "20", .account: "微信", .content: "小明还钱"])
        let chat = loaded(id)
        #expect(chat.question?.key.topic == .currency)
        try answer(.currency("CNY"), chat)
        #expect(chat.question == nil && chat.agreeable.count == 1)
        chat.agree(in: store)
        #expect(try FinancialLedgerReader.load(in: store).balances[wechat.lines[0].id] == 102_000)
    }

    /// The AI may leave the local currency empty although the note writes it.
    @Test func aCurrencyTheNoteWritesIsNotAskedEvenWhenTheAILeftItOut() throws {
        #expect(try income("小明微信给了我20新币").question == nil)
        func doubt(_ text: String, _ place: String, records: Int = 1) -> String? {
            let card = ParsingAccount(id: UUID(), name: "DBS", type: .bank, currencies: ["SGD"])
            return CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: nil, originalText: text,
                                                    account: card, location: place, records: records).doubt
        }
        #expect(doubt("买水果12马币", "MY") == nil)
        #expect(doubt("便利店 ¥500", "JP") == nil)
        #expect(doubt("拉面 1480", "JP") == CandidateIssueText.currencyMissing)
        // A bare "$" in Japan left empty by the AI is asked, not booked as yen.
        #expect(doubt("$12 snacks", "JP") == CandidateIssueText.currencyMissing)
        // One word, two records: it may belong to the other one.
        #expect(doubt("水果12马币，午饭20", "MY", records: 2) == CandidateIssueText.currencyMissing)
    }

    @Test func aMissingCurrencyIsNoDoubtWhenTheAccountFits() {
        let wallet = ParsingAccount(id: UUID(), name: "微信", type: .other, currencies: ["CNY"])
        let missing = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: "块", originalText: "20块",
                                                       account: wallet, location: "SG")
        #expect(missing == .init(currency: "SGD", doubt: CandidateIssueText.currencyMissing))
        let local = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: nil, originalText: "20",
                                                     account: wallet, location: "CN")
        #expect(local == .init(currency: "CNY", doubt: nil))
    }
}
