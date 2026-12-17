import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 5: "模型只摘、代码来判". The model reports the currency word it
/// saw; code decides each candidate's currency, and approval follows the
/// manual-entry rules. Mocked responses only prove the prompt and the local
/// handling, not real AI accuracy.
@MainActor
struct Release30ParsingTests {
    private let created = ISO8601DateFormatter().date(from: "2026-11-21T04:00:00Z")!

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func source(_ text: String, location: String = "SG") -> RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: created, location: location)
    }

    private func row(_ amount: String?, type: String? = "personalExpense", category: String? = "meal",
                     account: UUID? = nil, delta: String? = nil, currency: Any = NSNull(),
                     currencyText: Any = NSNull(), excerpt: String) -> [String: Any] {
        ["transactionDate": "2026-11-21", "type": type ?? NSNull(), "category": category ?? NSNull(),
         "description": "记录", "actualAmount": amount ?? NSNull(), "amountBasis": amount == nil ? "unknown" : "sgd",
         "paymentMethod": account == nil ? NSNull() : "sgdAccount",
         "movements": account.map { id -> [[String: Any]] in
            [["accountID": id.uuidString, "deltaAmount": (delta ?? amount).map { $0 as Any } ?? NSNull()]]
         } ?? [[String: Any]](),
         "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": excerpt,
         "currency": currency, "currencyText": currencyText, "ambiguities": [String]()]
    }

    private func decode(_ rows: [[String: Any]], _ source: RawEntrySourceSnapshot,
                        accounts: [ParsingAccount] = []) throws -> [ParsedTransactionCandidate] {
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        return try ParsingCandidateValidator.decode(data, source: source, accounts: accounts,
                                                    requiresCurrency: true).candidates
    }

    // MARK: Currency words

    @Test func longestNameWinsAndLatinNamesMatchWholeWordsOnly() {
        #expect(CurrencyMentions.classify("新台币") == .currency("TWD"))
        #expect(CurrencyMentions.classify("台币") == .currency("TWD"))
        #expect(CurrencyMentions.classify("新币") == .currency("SGD"))
        #expect(CurrencyMentions.classify("NT$") == .currency("TWD"))
        #expect(CurrencyMentions.classify("S$") == .currency("SGD"))
        #expect(CurrencyMentions.classify("RM") == .currency("MYR"))
        #expect(CurrencyMentions.classify("令吉") == .currency("MYR"))
        #expect(CurrencyMentions.classify("RMB") == .currency("CNY"))
        #expect(CurrencyMentions.classify("円") == .currency("JPY"))
        #expect(CurrencyMentions.classify("¥") == .ambiguous("¥"))
        #expect(CurrencyMentions.classify("$") == .ambiguous("$"))
        #expect(CurrencyMentions.classify("farm") == nil)
        #expect(CurrencyMentions.classify("块") == nil)
        #expect(CurrencyMentions.scan("在台北花了300新台币，又换了50新币") == [.currency("TWD"), .currency("SGD")])
        #expect(CurrencyMentions.scan("RM10 and a farm") == [.currency("MYR")])
    }

    // MARK: Who decides

    @Test func noWordFallsBackToTheMemoLocationNotTheModel() {
        let japan = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: nil,
                                                     originalText: "拉面 1480", account: nil, location: "JP")
        #expect(japan == .init(currency: "JPY", doubt: nil))
        // The model guessing a currency it never quoted is not trusted.
        let guessed = CandidateCurrencyDecision.decide(statedCurrency: "CNY", currencyText: nil,
                                                       originalText: "拉面 1480", account: nil, location: "JP")
        #expect(guessed == .init(currency: "JPY", doubt: CandidateIssueText.currencyUnverified))
    }

    @Test func aStatedWordBeatsTheLocationAndMustReallyBeInTheText() {
        let stated = CandidateCurrencyDecision.decide(statedCurrency: "SGD", currencyText: "新币",
                                                      originalText: "在日本吃饭花了20新币", account: nil, location: "JP")
        #expect(stated == .init(currency: "SGD", doubt: nil))
        let invented = CandidateCurrencyDecision.decide(statedCurrency: "JPY", currencyText: "日元",
                                                        originalText: "吃饭20", account: nil, location: "SG")
        #expect(invented == .init(currency: "SGD", doubt: CandidateIssueText.currencyUnverified))
    }

    @Test func ambiguousSymbolsAskAndCashButNotBankDecides() {
        let yen = CandidateCurrencyDecision.decide(statedCurrency: "JPY", currencyText: "¥",
                                                   originalText: "¥500 便利店", account: nil, location: "CN")
        // 提示词 1.0: a symbol the memo location's currency uses is that currency.
        #expect(yen == .init(currency: "CNY", doubt: nil))
        let dollar = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: "$",
                                                      originalText: "$12 lunch", account: nil, location: "SG")
        #expect(dollar == .init(currency: "SGD", doubt: nil))
        let dollarInJapan = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: "$",
                                                             originalText: "$12 lunch", account: nil, location: "JP")
        #expect(dollarInJapan.doubt == CandidateIssueText.currencyAmbiguous)
        let yenCash = ParsingAccount(id: UUID(), name: "日元现金", type: .cash, currencies: ["JPY"])
        #expect(CandidateCurrencyDecision.fallbackCurrency(account: yenCash, location: "SG") == "JPY")
        let twoCash = ParsingAccount(id: UUID(), name: "现金", type: .cash, currencies: ["SGD", "JPY"])
        #expect(CandidateCurrencyDecision.fallbackCurrency(account: twoCash, location: "JP") == "JPY")
        let cnyCard = ParsingAccount(id: UUID(), name: "人民币卡", type: .bank, currencies: ["CNY"],
                                     primaryCurrency: "CNY")
        #expect(CandidateCurrencyDecision.fallbackCurrency(account: cnyCard, location: "SG") == "SGD")
    }

    // MARK: Decoding

    @Test func eachCandidateInOneSentenceIsJudgedOnItsOwn() throws {
        let text = "午饭1200日元，咖啡5块"
        let candidates = try decode([
            row("-1200", currency: "JPY", currencyText: "日元", excerpt: "午饭1200日元"),
            row("-5", currency: NSNull(), currencyText: NSNull(), excerpt: "咖啡5块"),
        ], source(text, location: "SG"))
        #expect(candidates.map(\.currency) == ["JPY", "SGD"])
        #expect(candidates.allSatisfy { $0.ambiguities.isEmpty })
        #expect(candidates.map(\.actualAmountCents) == [-120_000, -500])
    }

    @Test func taiwanDollarsAndRinggitAreNotSingaporeDollars() throws {
        let text = "台北夜市 300新台币；吉隆坡 RM25 打车"
        let candidates = try decode([
            row("-300", currency: "TWD", currencyText: "新台币", excerpt: "台北夜市 300新台币"),
            row("-25", category: "transport", currency: "MYR", currencyText: "RM", excerpt: "吉隆坡 RM25 打车"),
        ], source(text))
        #expect(candidates.map(\.currency) == ["TWD", "MYR"])
    }

    /// 提示词 1.0: a withdrawal is now filled as an exchange (Release30PromptV1Tests
    /// covers approval); one without accounts asks for both ends.
    @Test func withdrawalsTransfersAndPayingForOthersAreRecordedByHand() throws {
        let text = "从DBS取了100新币现金"
        let candidate = try #require(try decode([
            row("0", type: "internalTransfer", category: nil, currency: "SGD", currencyText: "新币", excerpt: text)
        ], source(text)).first)
        #expect(candidate.type == .internalTransfer && candidate.actualAmountCents == 0)
        #expect(candidate.ambiguities.contains(CandidateIssueText.needsTransferEnds))
    }

    @Test func spendingFromCashWithoutTheCurrencyIsFlagged() throws {
        let cash = ParsingAccount(id: UUID(), name: "现金", type: .cash, currencies: ["SGD", "MYR"])
        let text = "现金付了1000日元"
        let candidate = try #require(try decode([
            row("-1000", account: cash.id, currency: "JPY", currencyText: "日元", excerpt: text)
        ], source(text), accounts: [cash]).first)
        #expect(candidate.currency == "JPY")
        #expect(candidate.ambiguities.contains(CandidateIssueText.cashLacksCurrency))
    }

    /// 2026-11-23: a transport card holds one currency, in either direction.
    @Test func anotherCurrencyOnATransportCardIsFlagged() throws {
        let card = ParsingAccount(id: UUID(), name: "交通卡", type: .transportCard, currencies: ["SGD"])
        let text = "交通卡退回500日元"
        let candidate = try #require(try decode([
            row("500", type: "personalIncome", category: "otherIncome", account: card.id,
                currency: "JPY", currencyText: "日元", excerpt: text)
        ], source(text), accounts: [card]).first)
        // 3.2 (用户 2026-12-17): no longer blocked; the card changes in its own
        // currency and, with only the yen amount known, waits (待补充).
        #expect(!candidate.ambiguities.contains(CandidateIssueText.singleCurrencyAccount))
        #expect(!candidate.ambiguities.contains(CandidateIssueText.cashLacksCurrency))
        #expect(candidate.secondCurrency == "SGD")
        #expect(candidate.movements == [ParsedAccountMovement(accountID: card.id, deltaCents: nil)])
    }

    @Test func liveResponsesMustCarryTableCurrencies() throws {
        let text = "午饭 12"
        var missing = row("-12", excerpt: text)
        missing.removeValue(forKey: "currency")
        missing.removeValue(forKey: "currencyText")
        #expect(throws: ParsingError.invalidResponse) { _ = try decode([missing], source(text)) }
        // 提示词 1.0: a currency outside the table fails this memo with its own message.
        #expect(throws: ParsingError.unsupportedCurrency) {
            _ = try decode([row("-12", currency: "USD", currencyText: "美元", excerpt: text)], source(text))
        }
    }

    @Test func promptAndSchemaComeFromTheTables() throws {
        let card = ParsingAccount(id: UUID(), name: "DBS", type: .bank, currencies: ["SGD", "JPY"],
                                  primaryCurrency: "SGD")
        let body = try ParsingContract.requestBody(source: source("拉面 1480", location: "JP"),
                                                   accounts: [card], modelID: AIProvider.openAI.defaultModel)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let text = try #require(json["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        let schema = try #require(format["schema"] as? [String: Any])
        let candidates = try #require((schema["properties"] as? [String: Any])?["candidates"] as? [String: Any])
        let item = try #require(candidates["items"] as? [String: Any])
        let properties = try #require(item["properties"] as? [String: Any])
        let currency = try #require(properties["currency"] as? [String: Any])
        #expect((currency["enum"] as? [Any])?.compactMap { $0 as? String } == CurrencyTable.all.map(\.code))
        #expect((item["required"] as? [String])?.contains("currencyText") == true)
        let instructions = try #require(json["instructions"] as? String)
        #expect(instructions.contains("币种只摘不猜"))
        // Generated from the table: names of other currencies that look alike.
        #expect(instructions.contains("“新台币”不是“新币”") && instructions.contains("“RMB”不是“RM”"))
        let input = try #require(((json["input"] as? [[String: Any]])?.first?["content"]) as? String)
        #expect(input.contains("\"currencies\":[\"SGD\",\"JPY\"]") && input.contains("新台币")
                && input.contains("\"location\":\"日本\""))
    }

    @Test func aMissingCurrencyFieldGetsTheUsualResend() async throws {
        final class KeyStore: APIKeyStore {
            func containsKey() throws -> Bool { true }
            func readKey() throws -> String? { UUID().uuidString + UUID().uuidString }
            func saveKey(_ key: String) throws {}
            func deleteKey() throws {}
        }
        let text = "拉面 1480日元"
        var calls = 0
        let parser = AITransactionParser(keyStore: KeyStore()) { request in
            calls += 1
            var candidate: [String: Any] = ["transactionDate": "2026-11-21", "type": "personalExpense",
                                            "category": "meal", "description": "拉面", "actualAmount": "-1480",
                                            "sourceExcerpt": text]
            if calls > 1 { candidate["currency"] = "JPY"; candidate["currencyText"] = "日元" }
            let content = String(decoding: try JSONSerialization.data(withJSONObject: ["candidates": [candidate]]),
                                 as: UTF8.self)
            let reply: [String: Any] = ["choices": [["index": 0, "finish_reason": "stop",
                                                     "message": ["role": "assistant", "content": content]]]]
            return (try JSONSerialization.data(withJSONObject: reply),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let group = try await parser.parse(source: source(text), accounts: [],
                                           modelID: AIProvider.deepSeek.defaultModel, provider: .deepSeek)
        #expect(calls == 2)
        #expect(group.candidates.first?.currency == "JPY")
    }

    // MARK: Approval follows the manual-entry rules

    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in lines.keys.sorted() where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func approve(_ candidate: ParsedTransactionCandidate, text: String, location: String = "JP",
                         in store: ModelContainer) throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: created, status: .needsReview)
        entry.locationCodeRaw = location
        context.insert(entry)
        let snapshot = RawEntrySourceSnapshot(entry)
        let parsed = ParsedCandidateGroup(id: UUID(), source: snapshot, candidates: [candidate], ambiguities: [])
        context.insert(PendingCandidateGroup(parsed: parsed))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: entry.id, position: 0))
        try context.save()
        let reviewer = CandidateReviewStore()
        let request = try reviewer.prepareApproval(groupID: parsed.id, expectedRevision: 0, in: store)
        let result = try reviewer.approve(request, in: store)
        return try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
            .filter { result.transactionIDs.contains($0.id) }
    }

    private func candidate(_ cents: Int64, _ currency: String, account: UUID?, text: String,
                           income: Bool = false) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(
            id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
            type: income ? .personalIncome : .personalExpense, category: income ? .otherIncome : .meal,
            transactionDescription: "记录", actualAmountCents: cents, amountBasis: .sgd,
            paymentMethod: account == nil ? nil : .sgdAccount,
            movements: account.map { [ParsedAccountMovement(accountID: $0, deltaCents: cents)] } ?? [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: text, ambiguities: [], currency: currency)
    }

    @Test func yenOnASingaporeCardWaitsForTheActualCharge() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        let text = "拉面 1480日元 刷DBS"
        let posted = try #require(try approve(candidate(-148_000, "JPY", account: card.id, text: text),
                                              text: text, in: store).first)
        #expect(posted.currencyCode == "JPY" && posted.locationCodeRaw == "JP")
        #expect(posted.isAwaitingAmount)
        #expect(posted.originalInput == text && posted.aiProcessingStatus == .succeeded)
        #expect(try FinancialLedgerReader.load(in: store).balances[card.lines[0].id] == 10_000)
    }

    @Test func yenIncomeToCashAddsTheLineButYenSpendingFromItIsRefused() throws {
        let store = try container()
        let cash = try account("现金", .cash, ["SGD": "20"], in: store)
        let text = "朋友给的红包 5000日元"
        _ = try approve(candidate(500_000, "JPY", account: cash.id, text: text, income: true), text: text, in: store)
        let lines = try #require(try AccountStore.groups(in: store).first { $0.id == cash.id }?.lines)
        let yen = try #require(lines.first { $0.currency == "JPY" })
        #expect(try FinancialLedgerReader.load(in: store).balances[yen.id] == 500_000)

        let other = try account("零钱包", .cash, ["SGD": "20"], in: store)
        let spend = "零钱包付了300日元"
        #expect(throws: ManualTransactionError.self) {
            _ = try approve(candidate(-30_000, "JPY", account: other.id, text: spend), text: spend, in: store)
        }
    }

    @Test func aLineInTheCurrencyIsUsedDirectly() throws {
        let store = try container()
        let card = try account("Wise", .bank, ["SGD": "0", "MYR": "200"], in: store)
        let myr = try #require(card.lines.first { $0.currency == "MYR" }?.id)
        let text = "Wise 付了 RM45.50"
        let posted = try #require(try approve(candidate(-4_550, "MYR", account: card.id, text: text),
                                              text: text, location: "MY", in: store).first)
        #expect(!posted.isAwaitingAmount && posted.currencyCode == "MYR")
        #expect(try FinancialLedgerReader.load(in: store).balances[myr] == 15_450)
    }
}
