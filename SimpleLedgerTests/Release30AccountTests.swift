import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 1: currency table, generic money text, multi-currency accounts.
@MainActor
struct Release30AccountTests {
    private func container() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                               cloudKitDatabase: .none)
        return try StoreUpgrader.openContainer(configuration)
    }

    private func cashDraft(_ lines: [(String, String)]) throws -> AccountDraft {
        var draft = AccountDraft()
        draft.name = "现金"
        try draft.setType(.cash)
        for (code, _) in lines where code != "SGD" { draft.addLine(code) }
        if !lines.contains(where: { $0.0 == "SGD" }) { draft.removeLine(draft.lines[0].id) }
        for (code, text) in lines {
            if let line = draft.lines.first(where: { $0.currency == code }) { draft.setBalanceText(text, for: line.id) }
        }
        return draft
    }

    // MARK: Tables and money text

    @Test func tablesAreConsistentAndLegacyDefaultsAreSGDSingapore() {
        let codes = CurrencyTable.all.map(\.code)
        #expect(codes == ["SGD", "JPY", "CNY", "MYR", "TWD"]) // MYR/TWD added 2026-11-21
        #expect(Set(codes).count == codes.count)
        #expect(CurrencyTable.all.allSatisfy { $0.decimals == 2 && !$0.aiNames.isEmpty })
        #expect(LocationTable.all.map(\.name) == ["新加坡", "日本", "中国", "马来西亚", "台湾"])
        #expect(LocationTable.location("TW")?.defaultCurrency == "TWD")
        #expect(LocationTable.location("MY")?.defaultCurrency == "MYR")
        #expect(LocationTable.all.allSatisfy { CurrencyTable.currency($0.defaultCurrency) != nil })
        #expect(CurrencyTable.legacyCode == "SGD" && LocationTable.legacyCode == "SG")
    }

    @Test func moneyTextPutsTheCurrencyCodeFirst() throws {
        #expect(Money.display(148_000, currency: "JPY") == "JPY 1,480.00")
        #expect(Money.display(-580, currency: "CNY") == "-CNY 5.80")
        #expect(Money.displaySigned(50_000) == "+SGD 500.00")
        #expect(AmountStyle.magnitude(-41_260, currency: "JPY") == "JPY 412.60")
        #expect(try Money.parse("1480", currency: "JPY") == 148_000)
        #expect(try Money.parse("0.5", currency: "JPY") == 50) // 日元也允许小数
        #expect(throws: ManualTransactionError.invalidAmount) { try Money.parse("1.234", currency: "CNY") }
        #expect(Money.formatted(Int64.min) == "-92233720368547758.08")
    }

    // MARK: Accounts

    @Test func cashAccountHoldsSeveralCurrenciesWithoutAPrimary() throws {
        let store = try container()
        let groupID = try #require(try AccountSaver().save(cashDraft([("SGD", "82.80"), ("JPY", "12000")]), in: store))
        let group = try #require(try AccountStore.groups(in: store).first)
        #expect(group.id == groupID && group.primaryCurrency == nil)
        #expect(group.lines.map(\.currency) == ["SGD", "JPY"])
        #expect(group.lines.map(\.initialBalanceCents) == [8_280, 1_200_000])
        let balances = try FinancialLedgerReader.load(in: store).balances
        #expect(group.lines.map { balances[$0.id] } == [8_280, 1_200_000])
        // Every currency line is offered for recording.
        #expect(Set(try AccountStore.load(in: store).map(\.currency)) == ["SGD", "JPY"])
    }

    @Test func cashAccountMayHoldOnlyAForeignCurrencyButNeverNone() throws {
        let store = try container()
        _ = try #require(try AccountSaver().save(cashDraft([("JPY", "0")]), in: store))
        #expect(try AccountStore.groups(in: store).first?.lines.map(\.currency) == ["JPY"])
        var empty = try cashDraft([("JPY", "0")])
        empty.removeLine(empty.lines[0].id)
        #expect(empty.lines.isEmpty)
        #expect(throws: AccountError.missingCurrency) { try empty.validatedBalances() }
    }

    @Test func bankPrimaryCurrencyIsChosenOnceAndItsLineCannotBeRemoved() throws {
        let store = try container()
        var draft = AccountDraft()
        draft.name = "人民币卡"
        draft.setPrimary("CNY")
        draft.setBalanceText("3450", for: draft.lines[0].id)
        draft.addLine("JPY")
        #expect(draft.lines.map(\.currency) == ["CNY", "JPY"])
        let groupID = try #require(try AccountSaver().save(draft, in: store))

        var edit = try #require(try accountDraft(groupID, in: store))
        #expect(!edit.canChoosePrimary)
        edit.setPrimary("SGD")
        #expect(edit.primaryCurrency == "CNY")
        edit.removeLine(edit.lines[0].id)
        #expect(edit.lines.map(\.currency) == ["CNY", "JPY"])
        let group = try #require(try AccountStore.groups(in: store).first)
        #expect(group.primaryCurrency == "CNY")
        #expect(group.lines.map(\.initialBalanceCents) == [345_000, 0])
    }

    @Test func removingALineHidesItsMoneyButKeepsHistoryAndReAddingStartsFresh() throws {
        let store = try container()
        let groupID = try #require(try AccountSaver().save(cashDraft([("SGD", "10"), ("JPY", "5000")]), in: store))
        let jpyID = try #require(try AccountStore.groups(in: store).first?.lines.first { $0.currency == "JPY" }?.id)

        var edit = try #require(try accountDraft(groupID, in: store))
        edit.removeLine(jpyID)
        #expect(try AccountSaver().save(edit, groupID: groupID, in: store) == groupID)
        #expect(try AccountStore.groups(in: store).first?.lines.map(\.currency) == ["SGD"])
        #expect(try AccountStore.names(in: store)[jpyID] == "现金")
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<SGDAccount>()).first { $0.id == jpyID })
        #expect(row.isDeleted && row.initialBalanceCents == 500_000) // nothing erased
        #expect(try FinancialLedgerReader.load(in: store).balances[jpyID] == 500_000)

        var again = try #require(try accountDraft(groupID, in: store))
        again.addLine("JPY")
        _ = try AccountSaver().save(again, groupID: groupID, in: store)
        let lines = try #require(try AccountStore.groups(in: store).first?.lines)
        let newJPY = try #require(lines.first { $0.currency == "JPY" })
        #expect(newJPY.id != jpyID && newJPY.initialBalanceCents == 0)
    }

    @Test func deletingAnAccountKeepsItsTransactionsCalculable() throws {
        let store = try container()
        var draft = AccountDraft()
        draft.name = "OCBC 卡"
        draft.setBalanceText("100", for: draft.lines[0].id)
        let groupID = try #require(try AccountSaver().save(draft, in: store))
        var spend = ManualTransactionDraft()
        spend.amountText = "5.80"
        spend.description = "午饭"
        spend.accountSelection = .account(groupID)
        _ = try ManualTransactionSaver().save(spend, in: store)

        try AccountSaver().delete(groupID: groupID, in: store)
        #expect(try AccountStore.groups(in: store).isEmpty)
        #expect(try AccountStore.load(in: store).isEmpty)
        #expect(try AccountStore.names(in: store)[groupID] == "OCBC 卡")
        let calculation = try FinancialLedgerReader.load(in: store)
        #expect(calculation.balances[groupID] == 9_420)
        #expect(calculation.expenseCents == 580)
        #expect(throws: AccountError.notFound) { try AccountSaver().delete(groupID: groupID, in: store) }
    }

    @Test func legacyAccountRowIsItsOwnSGDGroupAndKeepsItsID() throws {
        let store = try container()
        let context = ModelContext(store)
        let legacy = SGDAccount(name: "旧银行卡", type: .bank, initialBalanceCents: 1_000)
        context.insert(legacy)
        try context.save()
        let group = try #require(try AccountStore.groups(in: store).first)
        #expect(group.id == legacy.id && group.primaryCurrency == "SGD")
        #expect(group.lines.map(\.id) == [legacy.id])

        var edit = AccountDraft(group: group)
        edit.addLine("JPY")
        _ = try AccountSaver().save(edit, groupID: group.id, in: store)
        let rows = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(rows.count == 2 && rows.allSatisfy { $0.groupID == legacy.id })
        #expect(try AccountStore.load(in: store).map(\.currency).sorted() == ["JPY", "SGD"])
    }
}
