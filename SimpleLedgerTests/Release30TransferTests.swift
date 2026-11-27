import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 2: 兑换／转账 between the user's own account lines.
@MainActor
struct Release30TransferTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in lines.keys where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func balances(_ store: ModelContainer) throws -> [UUID: Int64] {
        try FinancialLedgerReader.load(in: store).balances
    }

    private func line(_ group: AccountGroupSnapshot, _ code: String, in store: ModelContainer) throws -> UUID {
        try #require(try AccountStore.groups(in: store).first { $0.id == group.id }?.lines.first { $0.currency == code }?.id)
    }

    @Test func sameCurrencyTransferDefaultsToEqualButKeepsAFee() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let ocbc = try account("OCBC 卡", .bank, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = ocbc.id
        draft.setFromAmount("100")
        #expect(draft.to.amountText == "100")
        draft.setToAmount("99")
        draft.setFromAmount("100.00")
        #expect(draft.to.amountText == "99") // the user's own figure stays
        _ = try #require(try ExchangeSaver().save(draft, in: store))
        let result = try FinancialLedgerReader.load(in: store)
        #expect(result.balances[try line(dbs, "SGD", in: store)] == 40_000)
        #expect(result.balances[try line(ocbc, "SGD", in: store)] == 9_900)
        #expect(result.incomeCents == 0 && result.expenseCents == 0)
    }

    @Test func cardToCashExchangeAddsTheYenLineToCash() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "20"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("170")
        #expect(draft.to.amountText.isEmpty) // different currencies never copy
        draft.setToAmount("20000")
        let id = try #require(try ExchangeSaver().save(draft, in: store))
        let balances = try balances(store)
        #expect(balances[try line(dbs, "SGD", in: store)] == 33_000)
        #expect(balances[try line(cash, "JPY", in: store)] == 2_000_000)
        #expect(balances[try line(cash, "SGD", in: store)] == 2_000)
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == id })
        #expect(row.type == .internalTransfer && row.transactionDescription == "DBS 卡 → 现金")
        #expect(try FinancialLedgerReader.load(in: store).netCents == 0)
    }

    @Test func storedTransferReopensAndEditsInPlace() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setFromAmount("50")
        let id = try #require(try ExchangeSaver().save(draft, in: store))
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == id })
        var reopened = try #require(ExchangeDraft(transaction: row, rows: try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())))
        #expect(reopened.from.groupID == dbs.id && reopened.from.amountText == "50.00")
        #expect(reopened.to.groupID == cash.id && reopened.to.amountText == "50.00")
        reopened.setFromAmount("60")
        reopened.setToAmount("60")
        #expect(try ExchangeSaver().save(reopened, id: id, in: store) == id)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try balances(store)[try line(cash, "SGD", in: store)] == 6_000)
    }

    @Test func refusesMissingPiecesSameLineAndSpendingACurrencyNotHeld() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "10"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.setFromAmount("10")
        #expect(throws: ExchangeError.missingAccount) { try ExchangeSaver().save(draft, in: store) }
        draft.to.groupID = dbs.id
        #expect(throws: ExchangeError.sameLine) { try ExchangeSaver().save(draft, in: store) }
        draft.to.groupID = cash.id
        draft.setFromAmount("")
        draft.setToAmount("")
        #expect(throws: ExchangeError.missingAmount) { try ExchangeSaver().save(draft, in: store) }
        var yen = ExchangeDraft(currency: "JPY")
        yen.from.groupID = cash.id
        yen.to.groupID = dbs.id
        yen.setFromAmount("100")
        #expect(throws: ExchangeError.fromLacksCurrency(account: "现金", currency: "JPY")) {
            try ExchangeSaver().save(yen, in: store)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func deletingAnExchangeThatFundedSpendingIsRefused() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("30")
        draft.setToAmount("3000")
        let exchangeID = try #require(try ExchangeSaver().save(draft, in: store))
        let jpy = try line(cash, "JPY", in: store)
        var spend = ManualTransactionDraft()
        spend.currency = "JPY"
        spend.amountText = "1000"
        spend.description = "车票"
        spend.accountSelection = .account(jpy)
        _ = try #require(try ManualTransactionSaver().save(spend, in: store))
        do {
            _ = try TransactionEditor().delete(id: exchangeID, in: store)
            Issue.record("expected the balance guard")
        } catch let error as BalanceGuardError {
            #expect(error.errorDescription == "删除这笔兑换／转账会让“现金”的 JPY 余额变成 -JPY 1,000.00。余额不能为负，请先记一笔兑换或转账。")
        }
    }

    // 3.0 内部修正（2026-11-27）：转入方没有所选币种时自动加这一行。

    @Test func bankReceivingANewCurrencyGetsTheLineAutomatically() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let youtrip = try account("Youtrip", .bank, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = youtrip.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("100")
        draft.setToAmount("11000")
        let saver = ExchangeSaver()
        _ = try #require(try saver.save(draft, in: store))
        #expect(saver.addedLine == AddedCurrencyLine(account: "Youtrip", currency: "JPY"))
        #expect(ExchangeSaver.notice(try #require(saver.addedLine)) == "已为 Youtrip 添加 JPY")
        let group = try #require(try AccountStore.groups(in: store).first { $0.id == youtrip.id })
        #expect(group.name == "Youtrip" && group.type == .bank && group.primaryCurrency == "SGD")
        let jpy = try #require(group.lines.first { $0.currency == "JPY" })
        #expect(jpy.initialBalanceCents == 0)
        let balances = try balances(store)
        #expect(balances[jpy.id] == 1_100_000)
        #expect(balances[try line(dbs, "SGD", in: store)] == 40_000)
    }

    @Test func existingLineAddsNothingAndSingleCurrencyAccountsStillRefuse() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        let ezlink = try account("EZ-Link", .transportCard, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setFromAmount("10")
        let saver = ExchangeSaver()
        _ = try #require(try saver.save(draft, in: store))
        #expect(saver.addedLine == nil)
        var yen = ExchangeDraft(currency: "SGD")
        yen.from.groupID = dbs.id
        yen.to.groupID = ezlink.id
        yen.setToCurrency("JPY")
        yen.setFromAmount("10")
        yen.setToAmount("1000")
        #expect(throws: ExchangeError.toSingleCurrency(account: "EZ-Link", currency: "JPY")) {
            try ExchangeSaver().save(yen, in: store)
        }
        #expect(try AccountStore.groups(in: store).first { $0.id == ezlink.id }?.lines.map(\.currency) == ["SGD"])
    }

    @Test func sendingSideWithoutTheCurrencyIsStillRefusedAndAddsNoLine() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let youtrip = try account("Youtrip", .bank, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "JPY")
        draft.from.groupID = dbs.id
        draft.to.groupID = youtrip.id
        draft.setFromAmount("1000")
        #expect(throws: ExchangeError.fromLacksCurrency(account: "DBS 卡", currency: "JPY")) {
            try ExchangeSaver().save(draft, in: store)
        }
        let groups = try AccountStore.groups(in: store)
        #expect(groups.first { $0.id == dbs.id }?.lines.map(\.currency) == ["SGD"])
        #expect(groups.first { $0.id == youtrip.id }?.lines.map(\.currency) == ["SGD"])
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func deletingTheExchangeKeepsTheAutoAddedLine() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let youtrip = try account("Youtrip", .bank, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = youtrip.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("100")
        draft.setToAmount("11000")
        let id = try #require(try ExchangeSaver().save(draft, in: store))
        let jpy = try line(youtrip, "JPY", in: store)
        #expect(try TransactionEditor().delete(id: id, in: store))
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try line(youtrip, "JPY", in: store) == jpy)
        let balances = try balances(store)
        #expect(balances[jpy] == 0)
        #expect(balances[try line(dbs, "SGD", in: store)] == 50_000)
    }
}
