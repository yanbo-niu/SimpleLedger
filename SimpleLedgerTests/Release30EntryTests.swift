import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 2: entries carry a currency; balances may not go negative.
@MainActor
struct Release30EntryTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    /// A cash account with the given opening amounts per currency.
    private func cash(_ lines: [String: String], in store: ModelContainer, type: SGDAccountType = .cash) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = type == .bank ? "OCBC 卡" : "现金"
        try draft.setType(type)
        for code in lines.keys where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func entry(_ amount: String, currency: String, income: Bool = false,
                       selection: ManualAccountSelection) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.type = income ? .personalIncome : .personalExpense
        draft.category = income ? .otherIncome : .meal
        draft.currency = currency
        draft.amountText = amount
        draft.description = income ? "收到" : "拉面"
        draft.accountSelection = selection
        return draft
    }

    private func balance(_ id: UUID, in store: ModelContainer) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[id]
    }

    @Test func locationDecidesTheDefaultCurrencyAndUnknownValuesFallBackToSingapore() throws {
        let defaults = try #require(UserDefaults(suiteName: "Release30Entry-\(UUID().uuidString)"))
        let settings = LocationSettings(defaults: defaults)
        #expect(settings.current == "SG" && settings.defaultCurrency == "SGD")
        settings.current = "JP"
        #expect(settings.defaultCurrency == "JPY")
        defaults.set("XX", forKey: LocationSettings.key)
        #expect(settings.current == "SG")
    }

    @Test func resolverPicksTheLineAddsForIncomeAndRefusesSpending() throws {
        let store = try container()
        let group = try cash(["JPY": "100"], in: store)
        let bank = try cash(["SGD": "10"], in: store, type: .bank)
        let jpy = try #require(group.lines.first?.id)
        #expect(AccountLineResolver.resolve(group, currency: "JPY", incoming: false) == .line(jpy))
        #expect(AccountLineResolver.resolve(group, currency: "CNY", incoming: true) == .newLine)
        #expect(AccountLineResolver.resolve(group, currency: "CNY", incoming: false) == .blockedNoCurrency)
        #expect(AccountLineResolver.resolve(bank, currency: "JPY", incoming: false) == .bankWithoutCurrency)
    }

    @Test func foreignCashSpendingUsesItsOwnLineAndStoresCurrencyAndLocation() throws {
        let store = try container()
        let group = try cash(["SGD": "50", "JPY": "5000"], in: store)
        let jpy = try #require(group.lines.first { $0.currency == "JPY" }?.id)
        let sgd = try #require(group.lines.first { $0.currency == "SGD" }?.id)
        var draft = entry("1480", currency: "JPY", selection: .account(jpy))
        draft.location = "JP"
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        #expect(try balance(jpy, in: store) == 352_000)
        #expect(try balance(sgd, in: store) == 5_000)
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == id })
        #expect(row.currencyCode == "JPY" && row.locationCode == "JP")
        // SGD totals never include the yen amount.
        #expect(try FinancialSummaryReader.load(in: store, period: .month, containing: .now).expenseCents == 0)
    }

    @Test func spendingFromAnSGDLineInAnotherCurrencyIsRefused() throws {
        let store = try container()
        let group = try cash(["SGD": "50"], in: store)
        let sgd = try #require(group.lines.first?.id)
        #expect(throws: ManualTransactionError.currencyMismatch) {
            try ManualTransactionSaver().save(entry("18", currency: "CNY", selection: .account(sgd)), in: store)
        }
        #expect(throws: ManualTransactionError.currencyNotInAccount) {
            try ManualTransactionSaver().save(entry("18", currency: "CNY", selection: .newCurrencyLine(group.id)), in: store)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try AccountStore.groups(in: store).first?.lines.count == 1)
    }

    @Test func incomeToCashAddsTheCurrencyLineInTheSameSave() throws {
        let store = try container()
        let group = try cash(["SGD": "50"], in: store)
        _ = try #require(try ManualTransactionSaver().save(
            entry("3000", currency: "JPY", income: true, selection: .newCurrencyLine(group.id)), in: store))
        let lines = try #require(try AccountStore.groups(in: store).first?.lines)
        let jpy = try #require(lines.first { $0.currency == "JPY" })
        #expect(jpy.initialBalanceCents == 0)
        #expect(try balance(jpy.id, in: store) == 300_000)
    }

    @Test func spendingDownToExactlyZeroIsAllowedButBelowIsRefusedWithPlainWords() throws {
        let store = try container()
        let group = try cash(["JPY": "3000"], in: store)
        let jpy = try #require(group.lines.first?.id)
        _ = try #require(try ManualTransactionSaver().save(entry("3000", currency: "JPY", selection: .account(jpy)), in: store))
        #expect(try balance(jpy, in: store) == 0)
        do {
            _ = try ManualTransactionSaver().save(entry("0.01", currency: "JPY", selection: .account(jpy)), in: store)
            Issue.record("expected the balance guard")
        } catch let error as BalanceGuardError {
            #expect(error.errorDescription == "保存这笔记录会让“现金”的 JPY 余额变成 -JPY 0.01。余额不能为负，请先记一笔兑换或转账。")
        }
    }

    @Test func editsDeletionsAndOpeningCorrectionsThatWouldGoNegativeAreRefused() throws {
        let store = try container()
        let group = try cash(["SGD": "10"], in: store)
        let line = try #require(group.lines.first?.id)
        let incomeID = try #require(try ManualTransactionSaver().save(
            entry("20", currency: "SGD", income: true, selection: .account(line)), in: store))
        _ = try #require(try ManualTransactionSaver().save(entry("25", currency: "SGD", selection: .account(line)), in: store))
        #expect(try balance(line, in: store) == 500)

        #expect(throws: BalanceGuardError.self) { try TransactionEditor().delete(id: incomeID, in: store) }
        var smaller = ManualTransactionDraft(transaction: try #require(
            try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == incomeID }))
        smaller.amountText = "10"
        #expect(throws: BalanceGuardError.self) { try TransactionEditor().update(id: incomeID, draft: smaller, in: store) }
        var opening = try #require(try accountDraft(group.id, in: store))
        opening.setBalanceText("0", for: line)
        #expect(throws: BalanceGuardError.self) { try AccountSaver().save(opening, groupID: group.id, in: store) }
        #expect(try balance(line, in: store) == 500)
    }

    @Test func aLineThatWasAlreadyNegativeOnlyBlocksChangesThatDeepenIt() throws {
        let store = try container()
        let context = ModelContext(store)
        let legacy = SGDAccount(name: "透支卡", type: .bank, initialBalanceCents: -1_000) // allowed before 3.0
        context.insert(legacy)
        try context.save()
        _ = try #require(try ManualTransactionSaver().save(
            entry("5", currency: "SGD", income: true, selection: .account(legacy.id)), in: store))
        #expect(try balance(legacy.id, in: store) == -500)
        #expect(throws: BalanceGuardError.self) {
            try ManualTransactionSaver().save(entry("1", currency: "SGD", selection: .account(legacy.id)), in: store)
        }
    }

    @Test func deletedLinesAreNeverCheckedAndOldRMBRecordsStillEdit() throws {
        let store = try container()
        var rmb = entry("8", currency: "SGD", selection: .rmb)
        rmb.description = "人民币午饭"
        let id = try #require(try ManualTransactionSaver().save(rmb, in: store))
        var edit = ManualTransactionDraft(transaction: try #require(
            try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == id }))
        #expect(edit.accountSelection == .rmb)
        edit.amountText = "9"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 900)
    }
}
