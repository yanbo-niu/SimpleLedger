import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.2 (用户 2026-12-17): a purchase in one currency paid from an account in
/// another currency. Every account type takes the change in its own currency
/// (a transport card or "other" account no longer blocks it); the AI fills
/// both amounts when the text has both, otherwise the change waits (待补充).
@MainActor
struct Release32Tests {
    private let created = Date(timeIntervalSince1970: 1_797_000_000)
    private let curry = "吃咖喱饭花了8新币 但是是用微信付的款 付了41.33元人民币"

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func account(_ name: String, _ type: SGDAccountType, _ currency: String, balance: String,
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currency) }
        draft.setBalanceText(balance, for: draft.lines[0].id)
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func source(_ text: String) -> RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: created, location: "SG")
    }

    private func decode(_ text: String, actual: String, category: String = "meal", type: String = "personalExpense",
                        account: AccountGroupSnapshot, delta: Any, currency: Any = NSNull(),
                        currencyText: Any = NSNull(), toCurrency: Any = NSNull(),
                        toCurrencyText: Any = NSNull()) throws -> ParsedTransactionCandidate {
        let row: [String: Any] = [
            "transactionDate": "2026-12-17", "type": type, "category": category, "description": "咖喱饭",
            "actualAmount": actual, "amountBasis": "sgd", "paymentMethod": "sgdAccount",
            "movements": [["accountID": account.id.uuidString, "deltaAmount": delta]],
            "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": text,
            "currency": currency, "currencyText": currencyText,
            "toCurrency": toCurrency, "toCurrencyText": toCurrencyText, "ambiguities": [String]()]
        let data = try JSONSerialization.data(withJSONObject: ["candidates": [row], "ambiguities": [String]()])
        let group = try ParsingCandidateValidator.decode(data, source: source(text),
                                                         accounts: [ParsingAccount(account)], requiresCurrency: true)
        return try #require(group.candidates.first)
    }

    /// Stores a pending group with one candidate; returns its group ID.
    private func store(_ candidate: ParsedTransactionCandidate, text: String, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: created, status: .needsReview)
        entry.locationCodeRaw = "SG"
        context.insert(entry)
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(entry),
                                          candidates: [candidate], ambiguities: [])
        context.insert(PendingCandidateGroup(parsed: parsed))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: entry.id, position: 0))
        try context.save()
        return parsed.id
    }

    private func approve(_ groupID: UUID, revision: Int = 0, in store: ModelContainer) throws -> [LedgerTransaction] {
        let reviewer = CandidateReviewStore()
        let request = try reviewer.prepareApproval(groupID: groupID, expectedRevision: revision, in: store)
        let result = try reviewer.approve(request, in: store)
        return try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
            .filter { result.transactionIDs.contains($0.id) }
    }

    private func balance(_ group: AccountGroupSnapshot, in store: ModelContainer) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[group.lines[0].id]
    }

    // MARK: AI

    @Test func bothAmountsInTheTextAreFilledAndConfirmable() throws {
        let db = try container()
        let wechat = try account("微信", .other, "CNY", balance: "500", in: db)
        let candidate = try decode(curry, actual: "-8.00", account: wechat, delta: "-41.33",
                                   currency: "SGD", currencyText: "新币",
                                   toCurrency: "CNY", toCurrencyText: "人民币")
        #expect(candidate.type == .personalExpense && candidate.category == .meal)
        #expect(candidate.currency == "SGD" && candidate.actualAmountCents == -800)
        #expect(candidate.secondCurrency == "CNY" && candidate.currency(ofMovement: 0) == "CNY")
        #expect(candidate.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: -4_133)])
        #expect(candidate.ambiguities.isEmpty)

        let posted = try #require(try approve(try store(candidate, text: curry, in: db), in: db).first)
        #expect(posted.currencyCode == "SGD" && !posted.isAwaitingAmount)
        #expect(try posted.readFinancials().actualAmountCents == -800)
        #expect(try balance(wechat, in: db) == 50_000 - 4_133)
        let item = try #require(try ForeignActivityReader.load(in: db).first)
        #expect(item.chargeCents == 4_133 && item.chargeCurrency == "CNY" && item.groupTitle == "微信 · CNY")
    }

    @Test func onlyTheForeignAmountWaitsInsteadOfBlocking() throws {
        let db = try container()
        let wechat = try account("微信", .other, "CNY", balance: "500", in: db)
        let text = "吃咖喱饭花了8新币 用微信付的"
        let candidate = try decode(text, actual: "-8.00", account: wechat, delta: "-8.00",
                                   currency: "SGD", currencyText: "新币")
        #expect(candidate.secondCurrency == "CNY")
        #expect(candidate.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: nil)])
        #expect(candidate.ambiguities.isEmpty)
        #expect(!candidate.ambiguities.contains(CandidateIssueText.singleCurrencyAccount))

        let posted = try #require(try approve(try store(candidate, text: text, in: db), in: db).first)
        #expect(posted.isAwaitingAmount)
        #expect(try balance(wechat, in: db) == 50_000)
        #expect(ForeignActivityReader.pendingCount(in: db) == 1)
    }

    @Test func aTransportCardTakesAForeignSpendToo() throws {
        let db = try container()
        let card = try account("交通卡", .transportCard, "SGD", balance: "20", in: db)
        let text = "在马来西亚坐地铁3令吉 交通卡扣了0.95新币"
        let candidate = try decode(text, actual: "-3.00", category: "transport", account: card, delta: "-0.95",
                                   currency: "MYR", currencyText: "令吉", toCurrency: "SGD", toCurrencyText: "新币")
        #expect(candidate.currency == "MYR" && candidate.secondCurrency == "SGD" && candidate.ambiguities.isEmpty)
        _ = try approve(try store(candidate, text: text, in: db), in: db)
        #expect(try balance(card, in: db) == 2_000 - 95)
    }

    @Test func aBankCardForeignSpendStillWaitsForItsCharge() throws {
        let db = try container()
        let dbs = try account("DBS", .bank, "SGD", balance: "100", in: db)
        let text = "拉面1480日元 DBS刷的"
        let candidate = try decode(text, actual: "-1480", account: dbs, delta: "-1480",
                                   currency: "JPY", currencyText: "日元")
        #expect(candidate.currency == "JPY" && candidate.secondCurrency == "SGD" && candidate.ambiguities.isEmpty)
        let posted = try #require(try approve(try store(candidate, text: text, in: db), in: db).first)
        #expect(posted.isAwaitingAmount && posted.currencyCode == "JPY")
        #expect(try balance(dbs, in: db) == 10_000)
        #expect(try ForeignActivityReader.load(in: db).first?.groupTitle == "DBS · 主币种 SGD")
    }

    @Test func aBankCardCandidateSavedBefore32StillWaitsAsBefore() throws {
        let db = try container()
        let dbs = try account("DBS", .bank, "SGD", balance: "100", in: db)
        let text = "拉面1480日元 DBS刷的"
        let old = ParsedTransactionCandidate(
            id: UUID(), transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "拉面", actualAmountCents: -148_000, amountBasis: .sgd,
            paymentMethod: .sgdAccount, movements: [ParsedAccountMovement(accountID: dbs.id, deltaCents: -148_000)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: text, ambiguities: [], currency: "JPY")
        let posted = try #require(try approve(try store(old, text: text, in: db), in: db).first)
        #expect(posted.isAwaitingAmount)
        #expect(try balance(dbs, in: db) == 10_000)
    }

    @Test func sameCurrencySpendsAreUnchanged() throws {
        let db = try container()
        let wechat = try account("微信", .other, "CNY", balance: "500", in: db)
        let text = "奶茶15元人民币 微信付的"
        let candidate = try decode(text, actual: "-15", category: "drinksAndSnacks", account: wechat,
                                   delta: "-15", currency: "CNY", currencyText: "人民币")
        #expect(candidate.secondCurrency == nil && candidate.ambiguities.isEmpty)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: -1_500)])
        let posted = try #require(try approve(try store(candidate, text: text, in: db), in: db).first)
        #expect(posted.crossCurrencySlot == nil)
        #expect(try balance(wechat, in: db) == 48_500)
    }

    @Test func cashWithoutTheCurrencyIsStillRefused() throws {
        let db = try container()
        let cash = try account("现金", .cash, "CNY", balance: "100", in: db)
        let text = "吃饭8新币 现金"
        let candidate = try decode(text, actual: "-8", account: cash, delta: "-8",
                                   currency: "SGD", currencyText: "新币")
        #expect(candidate.secondCurrency == nil)
        #expect(candidate.ambiguities.contains(CandidateIssueText.cashLacksCurrency))
    }

    // MARK: Edit candidate (编辑候选)

    @Test func editingFollowsTheAccountCurrencyAndClearsTheOldDoubt() throws {
        let db = try container()
        let wechat = try account("微信", .other, "CNY", balance: "500", in: db)
        let cash = try account("现金", .cash, "SGD", balance: "50", in: db)
        let groups = try AccountStore.groups(in: db)
        // A candidate as 3.1 saved it: SGD 8 on 微信, blocked by the old doubt.
        let old = ParsedTransactionCandidate(
            id: UUID(), transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "咖喱饭", actualAmountCents: -800, amountBasis: .sgd,
            paymentMethod: .sgdAccount, movements: [ParsedAccountMovement(accountID: wechat.id, deltaCents: -800)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: curry,
            ambiguities: [CandidateIssueText.singleCurrencyAccount], currency: "SGD")
        let groupID = try store(old, text: curry, in: db)

        var draft = CandidateEditDraft(candidate: old)
        draft.syncAccountCurrency(groups: groups)
        #expect(draft.hasCrossCurrencyMovement && draft.currency(ofMovement: 0) == "CNY")
        #expect(draft.movementDrafts[0].amountText.isEmpty)
        #expect(!draft.ambiguities.contains(CandidateIssueText.singleCurrencyAccount))

        // Switching to an account holding SGD goes back to one currency.
        var other = draft
        other.movementDrafts[0].accountID = cash.id
        other.syncAccountCurrency(groups: groups)
        #expect(!other.hasCrossCurrencyMovement && other.currency(ofMovement: 0) == "SGD")

        draft.movementDrafts[0].amountText = "-41.33"
        try CandidateReviewStore().saveCandidate(groupID: groupID, expectedRevision: 0, draft: draft, in: db)
        let saved = try #require(try ModelContext(db).fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        let snapshot = try saved.snapshot()
        #expect(snapshot.secondCurrency == "CNY" && snapshot.ambiguities.isEmpty)
        #expect(snapshot.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: -4_133)])

        let posted = try #require(try approve(groupID, revision: 1, in: db).first)
        #expect(posted.currencyCode == "SGD")
        #expect(try posted.readFinancials().actualAmountCents == -800)
        #expect(try balance(wechat, in: db) == 50_000 - 4_133)
    }

    @Test func anEmptyCrossCurrencyChangeSavesWithoutAFieldReminder() throws {
        let wechat = UUID()
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "咖喱饭", actualAmountCents: -800, amountBasis: .sgd,
            paymentMethod: .sgdAccount, movements: [ParsedAccountMovement(accountID: wechat, deltaCents: nil)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: curry, ambiguities: [],
            currency: "SGD", secondCurrency: "CNY")
        let checked = try CandidateReviewValidation.validate(candidate, source: source(curry), accountIDs: [wechat])
        #expect(checked.ambiguities.isEmpty && checked.secondCurrency == "CNY")
        // A second currency on a two-change personal record is still refused.
        let two = ParsedTransactionCandidate(
            id: UUID(), transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "咖喱饭", actualAmountCents: -800, amountBasis: .sgd,
            paymentMethod: .sgdAccount, movements: [ParsedAccountMovement(accountID: wechat, deltaCents: -800),
                                                    ParsedAccountMovement(accountID: UUID(), deltaCents: 800)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: curry, ambiguities: [],
            currency: "SGD", secondCurrency: "CNY")
        #expect(throws: (any Error).self) {
            try CandidateReviewValidation.validate(two, source: source(curry), accountIDs: [wechat])
        }
    }

    // MARK: Manual entry ("+" and 按原文记账)

    @Test func manualEntryOnAnOtherAccountTakesTheChargeInItsCurrency() throws {
        let db = try container()
        let wechat = try account("微信", .other, "CNY", balance: "500", in: db)
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "8"
        draft.category = .meal
        draft.description = "咖喱饭"
        draft.selectPayment(draft.paymentSelection(for: wechat))
        #expect(draft.accountSelection == .cardCharge(wechat.lines[0].id))
        #expect(!draft.isBlockedByCurrency(in: [wechat]))
        draft.chargeCurrency = draft.chargeCard(in: [wechat])?.currency
        #expect(draft.chargeCurrency == "CNY")
        draft.actualChargeText = "41.33"
        _ = try #require(try ManualTransactionSaver().save(draft, in: db))
        #expect(try balance(wechat, in: db) == 50_000 - 4_133)
    }

    // MARK: Prompt

    @Test func prompt13DescribesTheAccountSideCurrency() {
        #expect(ParsingContract.promptVersion == "1.4")
        #expect(ParsingContract.instructions.contains("toCurrency/toCurrencyText 描述账户那边的币种"))
        #expect(ParsingContract.instructions.contains("微信 -41.33、toCurrency=CNY"))
    }
}
