import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 (2026-11-23): a transport card or "other" account holds exactly one
/// currency, its primary currency in the editor; nothing adds a second one.
@MainActor
struct Release30SingleCurrencyTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func save(_ draft: AccountDraft, in store: ModelContainer) throws -> AccountGroupSnapshot {
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func transportCard(_ currency: String, balance: String, in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = "交通卡"
        try draft.setType(.transportCard)
        draft.setBalanceText(balance, for: draft.lines[0].id)
        return try save(draft, in: store)
    }

    // MARK: Draft

    @Test func newAccountStartsInTheLocationCurrency() {
        #expect(AccountDraft(defaultCurrency: "JPY").lines.map(\.currency) == ["JPY"])
        #expect(AccountDraft(defaultCurrency: "JPY").primaryCurrency == "JPY")
        #expect(AccountDraft(defaultCurrency: "XXX").lines.map(\.currency) == ["SGD"])
    }

    @Test func singleCurrencyTypesOfferNoExtraCurrencyAndPickLikeABankCard() throws {
        for type in [SGDAccountType.transportCard, .other] {
            var draft = AccountDraft(defaultCurrency: "SGD")
            try draft.setType(type)
            #expect(draft.showsPrimary && draft.canPickPrimary)
            #expect(draft.availableCurrencies.isEmpty)
            draft.addLine("JPY")
            #expect(draft.lines.map(\.currency) == ["SGD"])
            draft.setPrimary("CNY")
            #expect(draft.lines.map(\.currency) == ["CNY"] && draft.primaryCurrency == "CNY")
            #expect(draft.isPrimaryLine(draft.lines[0]))
            draft.removeLine(draft.lines[0].id)
            #expect(draft.lines.count == 1)
        }
        var cash = AccountDraft(defaultCurrency: "SGD")
        try cash.setType(.cash)
        #expect(!cash.showsPrimary && cash.availableCurrencies.count == CurrencyTable.all.count - 1)
    }

    @Test func switchingFromABankCardKeepsThePrimaryAndDropsZeroLines() throws {
        var draft = AccountDraft(defaultCurrency: "SGD")
        draft.setPrimary("JPY")
        draft.addLine("SGD")
        draft.addLine("CNY")
        draft.setBalanceText("12", for: draft.lines[0].id)
        try draft.setType(.other)
        #expect(draft.lines.map(\.currency) == ["JPY"] && draft.primaryCurrency == "JPY")
    }

    @Test func switchingFromCashKeepsTheFirstLineAndRefusesWhileAnotherLineHoldsMoney() throws {
        var draft = AccountDraft(defaultCurrency: "SGD")
        try draft.setType(.cash)
        draft.addLine("JPY")
        draft.setBalanceText("5000", for: draft.lines[1].id)
        #expect(throws: AccountError.otherCurrencyHasBalance(type: "交通卡", currency: "JPY")) {
            try draft.setType(.transportCard)
        }
        #expect(draft.type == .cash && draft.lines.count == 2)
        draft.setBalanceText("0", for: draft.lines[1].id)
        try draft.setType(.transportCard)
        #expect(draft.lines.map(\.currency) == ["SGD"] && draft.primaryCurrency == "SGD")
    }

    @Test func anExistingLineCountsItsRecordsNotJustItsOpeningAmount() throws {
        let store = try container()
        var cash = AccountDraft(defaultCurrency: "SGD")
        try cash.setType(.cash)
        cash.addLine("JPY")
        let group = try save(cash, in: store)
        let yen = try #require(group.lines.first { $0.currency == "JPY" })
        var income = ManualTransactionDraft()
        income.type = .personalIncome
        income.category = .otherIncome
        income.currency = "JPY"
        income.amountText = "1000"
        income.description = "退回"
        income.accountSelection = .account(yen.id)
        _ = try #require(try ManualTransactionSaver().save(income, in: store))

        var editing = try #require(try accountDraft(group.id, in: store))
        // Balances not loaded yet: unknown counts as money, so nothing changes.
        #expect(throws: AccountError.self) { try editing.setType(.other) }
        editing.setLedgerBalances(try FinancialLedgerReader.load(in: store).balances)
        #expect(throws: AccountError.otherCurrencyHasBalance(type: "其他", currency: "JPY")) {
            try editing.setType(.other)
        }
        #expect(editing.lines.count == 2)
    }

    @Test func aSingleCurrencyAccountIsSavedWithoutAStoredPrimaryAndOneLine() throws {
        let store = try container()
        let card = try transportCard("JPY", balance: "2000", in: store)
        #expect(card.type == .transportCard && card.primaryCurrency == nil)
        #expect(card.lines.map(\.currency) == ["JPY"] && card.lines[0].initialBalanceCents == 200_000)
        var reopened = try #require(try accountDraft(card.id, in: store))
        #expect(reopened.primaryCurrency == "JPY" && !reopened.canPickPrimary)
        reopened.setPrimary("SGD")
        #expect(reopened.lines.map(\.currency) == ["JPY"])
    }

    @Test func anExistingAccountBecomingABankCardGetsANewLineForAMissingPrimary() throws {
        let store = try container()
        var cash = AccountDraft(defaultCurrency: "SGD")
        try cash.setType(.cash)
        cash.setBalanceText("20", for: cash.lines[0].id)
        let wallet = try save(cash, in: store)
        let sgd = wallet.lines[0].id

        var editing = try #require(try accountDraft(wallet.id, in: store))
        editing.name = "DBS"
        try editing.setType(.bank)
        editing.setPrimary("JPY")
        #expect(editing.lines.map(\.currency) == ["JPY", "SGD"] && editing.lines[1].id == sgd)
        editing.setPrimary("CNY") // the unsaved line follows the choice
        #expect(editing.lines.map(\.currency) == ["CNY", "SGD"])
        _ = try #require(try AccountSaver().save(editing, groupID: wallet.id, in: store))

        let card = try #require(try AccountStore.groups(in: store).first { $0.id == wallet.id })
        #expect(card.type == .bank && card.primaryCurrency == "CNY")
        #expect(Set(card.lines.map(\.currency)) == ["CNY", "SGD"])
        #expect(card.lines.first { $0.id == sgd }?.currency == "SGD")
        #expect(try FinancialLedgerReader.load(in: store).balances[sgd] == 2_000)
    }

    // MARK: Nothing adds a second currency

    @Test func recordsInAnotherCurrencyAreRefused() throws {
        let store = try container()
        let card = try transportCard("SGD", balance: "20", in: store)
        #expect(AccountLineResolver.resolve(card, currency: "JPY", incoming: true) == .blockedNoCurrency)
        #expect(AccountLineResolver.resolve(card, currency: "JPY", incoming: false) == .blockedNoCurrency)

        var income = ManualTransactionDraft()
        income.type = .personalIncome
        income.category = .otherIncome
        income.currency = "JPY"
        income.amountText = "500"
        income.description = "退款"
        income.accountSelection = .newCurrencyLine(card.id)
        #expect(throws: ManualTransactionError.currencyNotInAccount) { try ManualTransactionSaver().save(income, in: store) }

        var cash = AccountDraft(defaultCurrency: "JPY")
        cash.name = "现金"
        try cash.setType(.cash)
        cash.setBalanceText("1000", for: cash.lines[0].id)
        let wallet = try save(cash, in: store)
        var exchange = ExchangeDraft(currency: "JPY")
        exchange.from.groupID = wallet.id
        exchange.to.groupID = card.id
        exchange.setFromAmount("100")
        #expect(throws: ExchangeError.toSingleCurrency(account: "交通卡", currency: "JPY")) {
            try ExchangeSaver().save(exchange, in: store)
        }
        #expect(try AccountStore.groups(in: store).first { $0.id == card.id }?.lines.count == 1)
    }

    @Test func importRefusesAnotherCurrencyForASingleCurrencyAccount() throws {
        let store = try container()
        _ = try transportCard("SGD", balance: "20", in: store)
        let columns: [LedgerCSVColumn: String] = [
            .date: "2026-03-02", .kind: "支出", .category: "正餐", .description: "便利店",
            .actual: "-300.00", .currency: "JPY", .location: "日本",
            .account1: "交通卡", .account1Currency: "JPY", .account1Change: "-300.00"]
        func cell(_ value: String) -> String { "\"" + value + "\"" }
        let text = "\u{FEFF}" + LedgerCSVFormat.headers.map(cell).joined(separator: ",") + "\r\n"
            + LedgerCSVColumn.allCases.map { cell(columns[$0] ?? "") }.joined(separator: ",") + "\r\n"
        do {
            _ = try LedgerCSVImporter.preview(Data(text.utf8), in: store)
            Issue.record("expected the import to be refused")
        } catch let LedgerCSVImportFailure.format(issues) {
            #expect(issues.map(\.line) == [2])
            #expect(issues[0].reason.contains("只能有一个币种"))
        }
    }
}
