import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 3: 待补充 card spends and exchange ends, actual charge, 外币往来.
@MainActor
struct Release30PendingTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         primary: String = "SGD", in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(primary) }
        for code in lines.keys where !draft.lines.contains(where: { $0.currency == code }) { draft.addLine(code) }
        if type != .bank, lines["SGD"] == nil { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func primary(_ group: AccountGroupSnapshot) throws -> UUID {
        try #require(AccountLineResolver.primaryLine(of: group))
    }

    private func spend(_ amount: String, _ currency: String, card: UUID, charge: String = "") -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.currency = currency
        draft.amountText = amount
        draft.description = "拉面"
        draft.accountSelection = .cardCharge(card)
        draft.actualChargeText = charge
        return draft
    }

    private func row(_ id: UUID, in store: ModelContainer) throws -> LedgerTransaction {
        try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == id })
    }

    private func balance(_ id: UUID, in store: ModelContainer) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[id]
    }

    @Test func foreignCardSpendWaitsWithoutMovingTheCardUntilTheChargeIsFilled() throws {
        let store = try container()
        let ocbc = try account("OCBC 卡", .bank, ["SGD": "560"], in: store)
        let line = try primary(ocbc)
        let id = try #require(try ManualTransactionSaver().save(spend("1480", "JPY", card: line), in: store))
        #expect(try balance(line, in: store) == 56_000)
        #expect(try row(id, in: store).isAwaitingAmount)
        #expect(ForeignActivityReader.pendingCount(in: store) == 1)
        #expect(ForeignActivityReader.pendingCardSpends(in: store)[ocbc.id] == 1)

        // Saving again without a charge keeps it waiting (no prompt, no block).
        var same = ManualTransactionDraft(transaction: try row(id, in: store))
        #expect(same.accountSelection == .cardCharge(line) && same.actualChargeText.isEmpty)
        same.description = "拉面 一兰"
        #expect(try TransactionEditor().update(id: id, draft: same, in: store))
        #expect(try row(id, in: store).isAwaitingAmount)

        var filled = ManualTransactionDraft(transaction: try row(id, in: store))
        filled.actualChargeText = "4.35"
        #expect(try TransactionEditor().update(id: id, draft: filled, in: store))
        #expect(try balance(line, in: store) == 55_565)
        let stored = try row(id, in: store)
        #expect(!stored.isAwaitingAmount && stored.crossCurrencyFilledAt != nil)
        #expect(stored.currencyCode == "JPY")
        #expect(try stored.readFinancials().actualAmountCents == -148_000)
        let items = try ForeignActivityReader.load(in: store)
        #expect(items.count == 1 && items[0].chargeCents == 435 && items[0].groupTitle == "OCBC 卡 · 主币种 SGD")
        #expect(ForeignActivityReader.pendingCount(in: store) == 0)
    }

    @Test func clearingTheChargeReturnsTheMoneyAndTheRecordToWaiting() throws {
        let store = try container()
        let line = try primary(try account("OCBC 卡", .bank, ["SGD": "100"], in: store))
        let id = try #require(try ManualTransactionSaver().save(spend("620", "JPY", card: line, charge: "5.80"), in: store))
        #expect(try balance(line, in: store) == 9_420)
        var cleared = ManualTransactionDraft(transaction: try row(id, in: store))
        #expect(cleared.actualChargeText == "5.80")
        cleared.actualChargeText = ""
        #expect(try TransactionEditor().update(id: id, draft: cleared, in: store))
        #expect(try balance(line, in: store) == 10_000)
        let waiting = try row(id, in: store)
        #expect(waiting.isAwaitingAmount && waiting.crossCurrencyFilledAt == nil)
    }

    @Test func preauthorisationChangesTheAmountAndFillsTheChargeInOneSave() throws {
        let store = try container()
        let line = try primary(try account("DBS 卡", .bank, ["SGD": "500"], in: store))
        let id = try #require(try ManualTransactionSaver().save(spend("20000", "JPY", card: line), in: store))
        var edit = ManualTransactionDraft(transaction: try row(id, in: store))
        edit.amountText = "15000"
        edit.actualChargeText = "150"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try row(id, in: store).readFinancials().actualAmountCents == -1_500_000)
        #expect(try balance(line, in: store) == 35_000)
    }

    @Test func switchingCardsFollowsWhetherTheNewCardHoldsTheCurrency() throws {
        let store = try container()
        let ocbc = try primary(try account("OCBC 卡", .bank, ["SGD": "100"], in: store))
        let dbs = try account("DBS 卡", .bank, ["SGD": "100", "JPY": "5000"], in: store)
        let cny = try primary(try account("人民币卡", .bank, ["CNY": "800"], primary: "CNY", in: store))
        let id = try #require(try ManualTransactionSaver().save(spend("1000", "JPY", card: ocbc), in: store))

        var toYenCard = ManualTransactionDraft(transaction: try row(id, in: store))
        let yenLine = try #require(dbs.lines.first { $0.currency == "JPY" }?.id)
        toYenCard.selectPayment(.account(yenLine))
        #expect(try TransactionEditor().update(id: id, draft: toYenCard, in: store))
        let ordinary = try row(id, in: store)
        #expect(!ordinary.isAwaitingAmount && ordinary.crossCurrencySlot == nil)
        #expect(try balance(yenLine, in: store) == 400_000)

        var toCNYCard = ManualTransactionDraft(transaction: try row(id, in: store))
        toCNYCard.selectPayment(.cardCharge(cny))
        #expect(try TransactionEditor().update(id: id, draft: toCNYCard, in: store))
        #expect(try row(id, in: store).isAwaitingAmount)
        #expect(try balance(yenLine, in: store) == 500_000)
        #expect(try ForeignActivityReader.load(in: store).first?.chargeCurrency == "CNY")
    }

    @Test func aChargeLargerThanTheCardHoldsIsRefused() throws {
        let store = try container()
        let line = try primary(try account("OCBC 卡", .bank, ["SGD": "10"], in: store))
        #expect(throws: BalanceGuardError.self) {
            try ManualTransactionSaver().save(spend("3000", "JPY", card: line, charge: "30"), in: store)
        }
        let id = try #require(try ManualTransactionSaver().save(spend("3000", "JPY", card: line), in: store))
        var edit = ManualTransactionDraft(transaction: try row(id, in: store))
        edit.actualChargeText = "30"
        #expect(throws: BalanceGuardError.self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
        #expect(try row(id, in: store).isAwaitingAmount)
    }

    @Test func atmYenWithdrawalLeavesTheCardEndToFillLater() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "10"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setToCurrency("JPY")
        draft.setToAmount("10000")
        let id = try #require(try ExchangeSaver().save(draft, in: store))
        let dbsLine = try primary(dbs)
        let yen = try #require(try AccountStore.groups(in: store).first { $0.id == cash.id }?.lines.first { $0.currency == "JPY" }?.id)
        #expect(try balance(dbsLine, in: store) == 50_000)
        #expect(try balance(yen, in: store) == 1_000_000)
        let item = try #require(try ForeignActivityReader.load(in: store).first)
        #expect(item.kind == .exchange && item.isAwaiting && item.chargeIsFrom)
        #expect(item.amountCents == 1_000_000 && item.currency == "JPY" && item.chargeAccountName == "DBS 卡")

        var reopened = try #require(try TransactionDetailReader.exchangeDraft(id: id, in: store))
        #expect(reopened.from.amountText.isEmpty && reopened.to.amountText == "10000.00")
        reopened.setFromAmount("85")
        #expect(try ExchangeSaver().save(reopened, id: id, in: store) == id)
        #expect(try balance(dbsLine, in: store) == 41_500)
        #expect(try ForeignActivityReader.load(in: store).first?.chargeCents == 8_500)
    }

    @Test func recentlyFilledRecordsComeNewestFirst() throws {
        let store = try container()
        let line = try primary(try account("OCBC 卡", .bank, ["SGD": "1000"], in: store))
        var ids: [UUID] = []
        for index in 0..<3 {
            var draft = spend("\(100 + index)", "JPY", card: line)
            draft.description = "第\(index)笔"
            ids.append(try #require(try ManualTransactionSaver().save(draft, in: store)))
        }
        for id in ids.reversed() {
            var edit = ManualTransactionDraft(transaction: try row(id, in: store))
            edit.actualChargeText = "1"
            _ = try TransactionEditor().update(id: id, draft: edit, in: store)
        }
        let filled = try ForeignActivityReader.load(in: store).filter { !$0.isAwaiting }
            .sorted { ($0.filledAt ?? .distantPast) > ($1.filledAt ?? .distantPast) }
        #expect(filled.map(\.title) == ["第0笔", "第1笔", "第2笔"])
    }
}
