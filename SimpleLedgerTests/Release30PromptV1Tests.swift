import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

private final class PromptV1FixtureToken {}

/// 3.0 提示词 1.0 (2026-12-06, 用户确认): tapping 转录 should almost always give
/// a record. Odd fields are tidied locally, guesses are flagged instead of
/// failing, exchanges and 资金往来 are filled by the AI, and the V2 → V3 store
/// upgrade (exchange receiving currency) keeps every record. Mocked responses
/// only prove the prompt and the local handling, not real AI accuracy.
@MainActor
struct Release30PromptV1Tests {
    private let created = ISO8601DateFormatter().date(from: "2026-11-21T04:00:00Z")!

    // MARK: V2 → V3 upgrade on a real 3.0 Beta store

    private func copyBetaFixture() throws -> URL {
        let source = try #require(Bundle(for: PromptV1FixtureToken.self)
            .url(forResource: "v3.0-beta-real", withExtension: "store"))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptV1Migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    private func configuration(_ url: URL) -> ModelConfiguration {
        ModelConfiguration(schema: SchemaV3.schema, url: url, cloudKitDatabase: .none)
    }

    private func snapshotCount(next url: URL) throws -> Int {
        let root = url.deletingLastPathComponent().appendingPathComponent(StoreSnapshot.folderName)
        guard FileManager.default.fileExists(atPath: root.path) else { return 0 }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter(\.hasDirectoryPath).count
    }

    private func readV2(_ url: URL) throws -> StoreInventory {
        let schema = Schema(versionedSchema: SchemaV2.self)
        return try StoreInventory.read(v2: ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, url: url, allowsSave: false,
                                                             cloudKitDatabase: .none)]))
    }

    @Test func realBetaStoreUpgradesToV3KeepingEveryRecordAndBalance() throws {
        let url = try copyBetaFixture()
        #expect(try StoreUpgrader.version(of: url) == .v2)
        let before = try readV2(url)
        let container = try StoreUpgrader.openContainer(configuration(url))
        #expect(try StoreUpgrader.version(of: url) == .v3)
        #expect(try snapshotCount(next: url) == 1)
        let after = try StoreInventory.read(current: container, includes30Columns: true)
        #expect(before == after)
        #expect(after.counts["LedgerTransaction"] == 4 && after.counts["SGDAccount"] == 5)
        #expect(after.counts["RawEntry"] == 3 && after.counts["PendingTransactionCandidate"] == 1)
        let balances = try FinancialLedgerReader.load(in: container).balances.values.sorted()
        #expect(balances == [0, 1_000, 1_420, 63_000, 2_500_000])
        // The old candidate reads back unchanged with no second currency, and
        // the upgrade never asks to clear records again.
        let old = try #require(try ModelContext(container).fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        #expect(old.secondCurrencyCodeRaw == nil)
        #expect(try old.snapshot().actualAmountCents == -120_000)
        #expect(!OldRecordsClearing.isPending(container))
        // Reopening takes no second snapshot.
        _ = try StoreUpgrader.openContainer(configuration(url))
        #expect(try snapshotCount(next: url) == 1)
    }

    @Test func aDifferenceAfterTheV3UpgradeRestoresTheBetaStore() throws {
        let url = try copyBetaFixture()
        #expect(throws: StoreUpgradeError.verificationFailed) {
            _ = try StoreUpgrader.openContainer(configuration(url), now: .now) { $0.counts["RawEntry"] = 9 }
        }
        #expect(try StoreUpgrader.version(of: url) == .v2)
        #expect(try readV2(url).counts["LedgerTransaction"] == 4)
        let container = try StoreUpgrader.openContainer(configuration(url))
        #expect(try StoreUpgrader.version(of: url) == .v3)
        #expect(try FinancialLedgerReader.load(in: container).balances.values.contains(2_500_000))
    }

    @Test func freshInstallCreatesAV3Store() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptV1Fresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        _ = try StoreUpgrader.openContainer(configuration(url))
        #expect(try StoreUpgrader.version(of: url) == .v3)
        #expect(try snapshotCount(next: url) == 0)
    }

    // MARK: Local tidy-up

    @Test func oddMoneyAndDatesAreTidiedWithoutGuessing() {
        #expect(LenientCandidateJSON.cleanMoney("-5.8元") == "-5.8")
        #expect(LenientCandidateJSON.cleanMoney("S$12.50") == "12.50")
        #expect(LenientCandidateJSON.cleanMoney("1,200") == "1200")
        #expect(LenientCandidateJSON.cleanMoney("−3") == "-3")
        #expect(LenientCandidateJSON.cleanMoney(NSNumber(value: 7)) == "7")
        #expect(LenientCandidateJSON.cleanMoney("1块2") == nil)
        #expect(LenientCandidateJSON.cleanMoney("1.234") == nil)
        #expect(LenientCandidateJSON.cleanMoney("五六块") == nil)
        #expect(LenientCandidateJSON.cleanDate("2026/11/5") == "2026-11-05")
        #expect(LenientCandidateJSON.cleanDate("2026年11月5日") == "2026-11-05")
        #expect(LenientCandidateJSON.cleanDate("昨天") == nil)
    }

    // MARK: Decoding

    private func source(_ text: String, location: String = "SG") -> RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: created, location: location)
    }

    private func row(_ amount: Any?, type: Any = "personalExpense", category: Any = "meal",
                     date: Any = "2026-11-21", movements: [[String: Any]] = [],
                     currency: Any = NSNull(), currencyText: Any = NSNull(),
                     extra: [String: Any] = [:], excerpt: String) -> [String: Any] {
        var value: [String: Any] = [
            "transactionDate": date, "type": type, "category": category, "description": "记录",
            "actualAmount": amount ?? NSNull(), "amountBasis": amount == nil ? "unknown" : "sgd",
            "paymentMethod": movements.isEmpty ? NSNull() : "sgdAccount", "movements": movements,
            "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": excerpt,
            "currency": currency, "currencyText": currencyText, "ambiguities": [String]()]
        for (key, item) in extra { value[key] = item }
        return value
    }

    private func move(_ id: UUID, _ amount: Any?) -> [String: Any] {
        ["accountID": id.uuidString, "deltaAmount": amount ?? NSNull()]
    }

    private func decode(_ rows: [[String: Any]], _ source: RawEntrySourceSnapshot,
                        accounts: [ParsingAccount] = []) throws -> [ParsedTransactionCandidate] {
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        return try ParsingCandidateValidator.decode(data, source: source, accounts: accounts,
                                                    requiresCurrency: true).candidates
    }

    @Test func oneBadFieldEmptiesOnlyThatFieldNotTheMemo() throws {
        let text = "午饭5.8元，奶茶"
        let candidates = try decode([
            row("-5.8元", date: "2026/11/21", excerpt: "午饭5.8元"),
            row("大概几块", category: "notACategory", date: "某天", excerpt: "奶茶"),
        ], source(text))
        #expect(candidates.count == 2)
        #expect(candidates[0].actualAmountCents == -580 && candidates[0].ambiguities.isEmpty)
        #expect(candidates[1].actualAmountCents == nil)
        #expect(candidates[1].category == .otherExpense)
        // An unreadable date becomes the day the memo was saved.
        #expect(candidates[1].transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
    }

    /// 3.15: a real currency prices a purchase; what is none still fails.
    @Test func whatIsNoCurrencyFailsThisMemo() throws {
        let text = "吃饭花了80比特币"
        #expect(throws: ParsingError.unsupportedCurrency) {
            _ = try decode([row("-80", extra: ["unsupportedCurrencyText": "比特币"], excerpt: text)], source(text))
        }
        let hong = try #require(try decode([row("-80", extra: ["unsupportedCurrencyText": "港币"], excerpt: "吃饭80港币")],
                                           source("吃饭80港币")).first)
        #expect(hong.currency == "HKD" && hong.actualAmountCents == -8_000)
        // Claimed without any word for it in the note: asked, never recorded as USD.
        let claimed = try #require(try decode([row("-12", currency: "USD", excerpt: "午饭 12")], source("午饭 12")).first)
        #expect(claimed.currency == "SGD" && claimed.ambiguities.contains(CandidateIssueText.currencyUnverified))
    }

    @Test func dollarAndYenSymbolsFollowTheMemoLocation() throws {
        let dollar = try #require(try decode([row("-12", currencyText: "$", excerpt: "午饭 $12")],
                                             source("午饭 $12")).first)
        #expect(dollar.currency == "SGD" && dollar.ambiguities.isEmpty)
        let yen = try #require(try decode([row("-500", currencyText: "¥", excerpt: "¥500 便利店")],
                                          source("¥500 便利店", location: "JP")).first)
        #expect(yen.currency == "JPY" && yen.ambiguities.isEmpty)
        let yenInSingapore = try #require(try decode([row("-500", currencyText: "¥", excerpt: "¥500")],
                                                     source("¥500")).first)
        #expect(yenInSingapore.ambiguities.contains(CandidateIssueText.currencyAmbiguous))
    }

    @Test func noCardNamedAmongSeveralBanksIsUnassignedWithoutADoubt() throws {
        let text = "刷卡买饮料 2"
        let unassigned: [String: Any] = ["accountID": NSNull(), "deltaAmount": "-2"]
        let candidate = try #require(try decode([row("-2", category: "drinksAndSnacks", movements: [unassigned],
                                                     excerpt: text)], source(text)).first)
        #expect(candidate.movements.isEmpty && candidate.paymentMethod == nil)
        #expect(candidate.ambiguities.isEmpty)
    }

    @Test func anUnclearDirectionIsAnExpenseAndFlagged() throws {
        let text = "小明 20"
        let candidate = try #require(try decode([row("20", type: NSNull(), category: NSNull(), excerpt: text)],
                                                source(text)).first)
        #expect(candidate.type == .personalExpense && candidate.actualAmountCents == -2_000)
        #expect(candidate.category == .otherExpense)
        #expect(candidate.ambiguities == [CandidateIssueText.directionGuessed])
    }

    @Test func aWrongDirectionCategoryBecomesOther() throws {
        let text = "工资 3000"
        let candidate = try #require(try decode([row("3000", type: "personalIncome", category: "meal",
                                                     excerpt: text)], source(text)).first)
        #expect(candidate.category == .otherIncome && candidate.actualAmountCents == 300_000)
        #expect(candidate.ambiguities.isEmpty)
    }

    @Test func balanceAdjustmentsAreStillRecordedByHand() throws {
        let text = "现金余额改为100"
        let candidate = try #require(try decode([row("100", type: "balanceAdjustment", category: NSNull(),
                                                     excerpt: text)], source(text)).first)
        #expect(candidate.ambiguities.contains(CandidateIssueText.recordAdjustmentManually))
    }

    // MARK: Exchanges and 资金往来 filled by the AI

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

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

    private func parsing(_ group: AccountGroupSnapshot) -> ParsingAccount {
        ParsingAccount(id: group.id, name: group.name, type: group.type, currencies: group.lines.map(\.currency))
    }

    private func approve(_ candidate: ParsedTransactionCandidate, text: String, location: String = "SG",
                         in store: ModelContainer) throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: created, status: .needsReview)
        entry.locationCodeRaw = location
        context.insert(entry)
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(entry),
                                          candidates: [candidate], ambiguities: [])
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

    private func balance(_ group: UUID, _ currency: String, in store: ModelContainer) throws -> Int64? {
        let line = try AccountStore.groups(in: store).first { $0.id == group }?.lines.first { $0.currency == currency }
        guard let line else { return nil }
        return try FinancialLedgerReader.load(in: store).balances[line.id]
    }

    @Test func aWithdrawalIsFilledAsAnExchangeAndMovesBothAccounts() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        let text = "DBS取了50现金"
        let candidate = try #require(try decode([
            row("0", type: "internalTransfer", category: NSNull(),
                movements: [move(card.id, "-50"), move(cash.id, "50")], excerpt: text)
        ], source(text), accounts: [parsing(card), parsing(cash)]).first)
        #expect(candidate.type == .internalTransfer && candidate.ambiguities.isEmpty)
        #expect(candidate.secondCurrency == nil)
        _ = try approve(candidate, text: text, in: store)
        #expect(try balance(card.id, "SGD", in: store) == 5_000)
        #expect(try balance(cash.id, "SGD", in: store) == 5_000)
    }

    @Test func aCrossCurrencyExchangeKeepsBothCurrenciesAndAddsTheLine() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "200"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        let text = "用100新币在DBS换了11000日元现金"
        let candidate = try #require(try decode([
            row("0", type: "internalTransfer", category: NSNull(),
                movements: [move(card.id, "-100"), move(cash.id, "11000")],
                currency: "SGD", currencyText: "新币",
                extra: ["toCurrency": "JPY", "toCurrencyText": "日元"], excerpt: text)
        ], source(text), accounts: [parsing(card), parsing(cash)]).first)
        #expect(candidate.currency == "SGD" && candidate.secondCurrency == "JPY")
        #expect(candidate.ambiguities.isEmpty)

        // Stored and read back with the second currency.
        let check = try container()
        let context = ModelContext(check)
        let row = PendingTransactionCandidate(parsed: candidate, groupID: UUID(), sourceRawEntryID: UUID(), position: 0)
        context.insert(row)
        try context.save()
        let stored = try #require(try ModelContext(check).fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        #expect(stored.secondCurrencyCodeRaw == "JPY")
        #expect(try stored.snapshot().secondCurrency == "JPY")

        _ = try approve(candidate, text: text, in: store)
        #expect(try balance(card.id, "SGD", in: store) == 10_000)
        #expect(try balance(cash.id, "JPY", in: store) == 1_100_000)
    }

    @Test func anExchangeWithOneAmountWaitsForTheOtherEnd() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "200"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        let text = "在DBS换了11000日元现金"
        let candidate = try #require(try decode([
            row("0", type: "internalTransfer", category: NSNull(),
                movements: [move(card.id, NSNull()), move(cash.id, "11000")],
                extra: ["toCurrency": "JPY", "toCurrencyText": "日元"], excerpt: text)
        ], source(text), accounts: [parsing(card), parsing(cash)]).first)
        #expect(candidate.secondCurrency == "JPY" && candidate.ambiguities.isEmpty)
        let posted = try #require(try approve(candidate, text: text, in: store).first)
        #expect(posted.isAwaitingAmount)
        #expect(try balance(card.id, "SGD", in: store) == 20_000)
        #expect(try balance(cash.id, "JPY", in: store) == 1_100_000)
    }

    @Test func anExchangeMissingAnEndOrAnyAmountAsks() throws {
        let card = ParsingAccount(id: UUID(), name: "DBS", type: .bank, currencies: ["SGD"])
        let text = "转账"
        let oneEnd = try #require(try decode([
            row("0", type: "internalTransfer", category: NSNull(), movements: [move(card.id, "-20")], excerpt: text)
        ], source(text), accounts: [card]).first)
        #expect(oneEnd.ambiguities.contains(CandidateIssueText.needsTransferEnds))
    }

    @Test func payingForSomeoneIsAFundMovementThatOnlyMovesTheAccount() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        let text = "帮舍友给别人转了10块钱"
        let candidate = try #require(try decode([
            row("0", type: "nonPersonalPayment", category: NSNull(),
                movements: [move(card.id, "-10")], excerpt: text)
        ], source(text), accounts: [parsing(card)]).first)
        #expect(candidate.type == .nonPersonalPayment && candidate.actualAmountCents == 0)
        #expect(candidate.ambiguities.isEmpty)
        let posted = try #require(try approve(candidate, text: text, in: store).first)
        #expect(posted.type == .nonPersonalPayment)
        #expect(try balance(card.id, "SGD", in: store) == 9_000)
    }

    /// 2026-12-09 (用户选修法 A): 资金往来 with no account named keeps the
    /// amount on an account-less change; choosing the account lets it post.
    @Test func aFundMovementWithNoAccountKeepsItsAmountUntilAnAccountIsChosen() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        let text = "帮舍友付了20块房租"
        let candidate = try #require(try decode([
            row("0", type: "nonPersonalPayment", category: NSNull(),
                movements: [["accountID": NSNull(), "deltaAmount": "-20"]], excerpt: text)
        ], source(text), accounts: [parsing(card)]).first)
        #expect(candidate.type == .nonPersonalPayment && candidate.actualAmountCents == 0)
        #expect(candidate.movements.count == 1)
        #expect(candidate.movements.first?.accountID == nil && candidate.movements.first?.deltaCents == -2_000)
        #expect(candidate.ambiguities.contains(CandidateIssueText.needsAccount))
        #expect(CandidatePresentation.rowAmount(candidate)?.cents == 0)
        #expect(CandidatePresentation.rowAmount(candidate)?.text.contains("20") == true)

        // Stored and read back with the amount.
        let check = try container()
        let context = ModelContext(check)
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: UUID(), sourceRawEntryID: UUID(), position: 0))
        try context.save()
        let stored = try #require(try ModelContext(check).fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        #expect(try stored.snapshot().movements.first?.deltaCents == -2_000)

        let chosen = ParsedTransactionCandidate(
            id: candidate.id, transactionDate: candidate.transactionDate, type: candidate.type,
            category: nil, transactionDescription: candidate.transactionDescription,
            actualAmountCents: 0, amountBasis: candidate.amountBasis, paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: card.id, deltaCents: -2_000)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: candidate.sourceExcerpt, ambiguities: [],
            currency: candidate.currency)
        let posted = try #require(try approve(chosen, text: text, in: store).first)
        #expect(posted.type == .nonPersonalPayment)
        #expect(try balance(card.id, "SGD", in: store) == 8_000)
    }

    @Test func aFundMovementAmountLeftInActualAmountMovesToTheAccountChange() throws {
        let text = "朋友还我30"
        let rescued = try #require(try decode([
            row("30", type: "nonPersonalPayment", category: NSNull(), excerpt: text)
        ], source(text)).first)
        #expect(rescued.actualAmountCents == 0)
        #expect(rescued.movements.first?.accountID == nil && rescued.movements.first?.deltaCents == 3_000)
        #expect(rescued.ambiguities.contains(CandidateIssueText.needsAccount))

        // Neither an account nor an amount: still 未指定, nothing to ask.
        let none = try #require(try decode([
            row("0", type: "nonPersonalPayment", category: NSNull(), excerpt: "代付")
        ], source("代付")).first)
        #expect(none.movements.isEmpty && none.paymentMethod == nil)
    }

    // MARK: Prompt and schema

    @Test func promptV1AndSchemaCarryTheNewFields() throws {
        let instructions = ParsingContract.instructions
        // 英文本地化阶段 4（2026-12-07，用户确认）：提示词升到 1.1。
        // 1.2（2026-12-09，用户选修法 A）：资金往来没说账户时金额照填。
        #expect(ParsingContract.promptVersion == "1.7")
        #expect(instructions.contains("提示词 1.7"))
        #expect(instructions.contains("accountID=null、deltaAmount 照填"))
        #expect(instructions.contains("internalTransfer（兑换／转账）") && instructions.contains("nonPersonalPayment（资金往来）"))
        #expect(instructions.contains("unsupportedCurrencyText"))
        #expect(!instructions.contains("手动记"))
        let body = try ParsingContract.requestBody(source: source("午饭 12"), accounts: [],
                                                   modelID: AIProvider.openAI.defaultModel)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let format = try #require((json["text"] as? [String: Any])?["format"] as? [String: Any])
        let schema = try #require(format["schema"] as? [String: Any])
        let candidates = try #require((schema["properties"] as? [String: Any])?["candidates"] as? [String: Any])
        let item = try #require(candidates["items"] as? [String: Any])
        let required = try #require(item["required"] as? [String])
        for key in ["toCurrency", "toCurrencyText", "unsupportedCurrencyText"] {
            #expect(required.contains(key), "missing \(key)")
        }
    }
}
