import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// "填实际余额" records exactly one balance adjustment for the difference:
/// actual personal amount 0, a single movement on the chosen account.
@MainActor
struct BalanceAdjustmentTests {
    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test func differenceUsesCheckedIntegerArithmetic() throws {
        #expect(try BalanceAdjustmentMath.difference(actual: 19_300, current: 18_800) == 500)
        #expect(try BalanceAdjustmentMath.difference(actual: -580, current: 1_000) == -1_580)
        #expect(try BalanceAdjustmentMath.difference(actual: 1_000, current: 1_000) == 0)
        #expect(throws: FinancialError.self) {
            try BalanceAdjustmentMath.difference(actual: .max, current: -1)
        }
    }

    @Test func savedAdjustmentBringsBalanceToTheEnteredAmountWithoutPersonalAmount() throws {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 100_000)
        let cash = SGDAccount(name: "现金", type: .cash, initialBalanceCents: 5_000)
        context.insert(bank)
        context.insert(cash)
        try context.save()

        let before = try FinancialLedgerReader.load(in: store)
        let current = try #require(before.balances[bank.id])
        let difference = try BalanceAdjustmentMath.difference(actual: 122_600, current: current)
        let draft = BalanceAdjustmentMath.draft(accountID: bank.id, accountName: "银行卡1",
                                                differenceCents: difference, notes: "对账",
                                                availableAccountIDs: [bank.id, cash.id])
        #expect(try ManualTransactionSaver().save(draft, in: store) != nil)

        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.balances[bank.id] == 122_600)
        #expect(after.balances[cash.id] == 5_000)
        let read = ModelContext(store)
        let saved = try #require(try read.fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        #expect(saved.type == .balanceAdjustment)
        #expect(saved.transactionDescription == "银行卡1余额调整")
        #expect(saved.notes == "对账")
        let values = try saved.readFinancials()
        #expect(values.actualAmountCents == 0)
        #expect(values.movements == [AccountMovement(accountID: bank.id, deltaCents: 22_600)])
    }
}
