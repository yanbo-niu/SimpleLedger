import Foundation
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialEngineTests {
    private let bank = UUID()
    private let cash = UUID()

    private func account(_ id: UUID, opening: Int64 = 10_000) -> FinancialAccount {
        FinancialAccount(id: id, initialBalanceCents: opening)
    }

    private func record(
        actual: Int64,
        movements: [AccountMovement] = [],
        method: PaymentMethod? = nil,
        approved: Bool = true,
        id: UUID = UUID()
    ) -> FinancialRecord {
        FinancialRecord(id: id, financials: TransactionFinancials(
            actualAmountCents: actual, movements: movements, paymentMethod: method
        ), isApproved: approved)
    }

    @Test func ordinaryExpenseAndIncomeUseSignedPersonalAmounts() throws {
        let expense = record(actual: -580, movements: [.init(accountID: bank, deltaCents: -580)], method: .sgdAccount)
        let income = record(actual: 1_250, movements: [.init(accountID: bank, deltaCents: 1_250)], method: .sgdAccount)
        let expenseOnly = try FinancialEngine.calculate(accounts: [account(bank)], transactions: [expense])
        #expect(expenseOnly.balances[bank] == 9_420)
        #expect(expenseOnly.expenseCents == 580)
        #expect(expenseOnly.incomeCents == 0)
        #expect(expenseOnly.netCents == -580)
        let combined = try FinancialEngine.calculate(accounts: [account(bank)], transactions: [expense, income])
        #expect(combined.balances[bank] == 10_670)
        #expect(combined.expenseCents == 580)
        #expect(combined.incomeCents == 1_250)
        #expect(combined.netCents == 670)
        #expect(combined.excludedTransactionIDs.isEmpty)
    }

    @Test func unspecifiedAccountAndRMBSpendingNeverInventMovements() throws {
        let result = try FinancialEngine.calculate(accounts: [account(bank)], transactions: [
            record(actual: -580),
            record(actual: -800, method: .rmb),
            record(actual: 1_250)
        ])
        #expect(result.balances == [bank: 10_000])
        #expect(result.expenseCents == 1_380)
        #expect(result.incomeCents == 1_250)
        #expect(result.netCents == -130)
    }

    @Test func zeroActualAndIndependentPositiveNegativeMovementsDoNotCreatePersonalTotals() throws {
        let result = try FinancialEngine.calculate(accounts: [account(bank), account(cash, opening: 2_000)], transactions: [
            record(actual: 0, movements: [
                .init(accountID: bank, deltaCents: 1_000),
                .init(accountID: cash, deltaCents: -600)
            ]),
            record(actual: 0)
        ])
        #expect(result.balances == [bank: 11_000, cash: 1_400])
        #expect(result.expenseCents == 0)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == 0)
    }

    @Test func personalAmountIsNeverDerivedFromMovementSum() throws {
        let result = try FinancialEngine.calculate(accounts: [account(bank)], transactions: [
            record(actual: -1_000, movements: [.init(accountID: bank, deltaCents: -2_000)]),
            record(actual: 0, movements: [.init(accountID: bank, deltaCents: 1_000)]),
            record(actual: 200)
        ])
        #expect(result.expenseCents == 1_000)
        #expect(result.incomeCents == 200)
        #expect(result.netCents == -800)
        #expect(result.balances[bank] == 9_000)
    }

    @Test func unapprovedAndUnresolvedRecordsAreExcludedBeforeCalculation() throws {
        let pending = record(actual: Int64.min, movements: [.init(accountID: UUID(), deltaCents: Int64.max)], approved: false)
        let unresolved = FinancialRecord(id: UUID(), financials: nil, isApproved: false)
        let result = try FinancialEngine.calculate(accounts: [account(bank)], transactions: [
            pending, unresolved, record(actual: -580)
        ])
        #expect(result.excludedTransactionIDs == Set([pending.id, unresolved.id]))
        #expect(result.balances[bank] == 10_000)
        #expect(result.expenseCents == 580)
        #expect(result.incomeCents == 0)
        #expect(throws: (any Error).self) {
            try FinancialEngine.calculate(accounts: [account(bank)], transactions: [
                FinancialRecord(id: UUID(), financials: nil, isApproved: true)
            ])
        }
    }

    @Test func invalidMovementCountsReferencesAndDuplicateAccountsAreRejected() throws {
        let third = UUID()
        let invalid = [
            TransactionFinancials(actualAmountCents: -100, movements: [.init(accountID: UUID(), deltaCents: -100)]),
            TransactionFinancials(actualAmountCents: 0, movements: [
                .init(accountID: bank, deltaCents: -100), .init(accountID: bank, deltaCents: 100)
            ]),
            TransactionFinancials(actualAmountCents: 0, movements: [
                .init(accountID: bank, deltaCents: -100), .init(accountID: cash, deltaCents: 50),
                .init(accountID: third, deltaCents: 50)
            ])
        ]
        for values in invalid {
            #expect(throws: (any Error).self) {
                try FinancialEngine.validate(values, accountIDs: [bank, cash, third])
            }
        }
        #expect(throws: (any Error).self) {
            try FinancialEngine.validate(TransactionFinancials(actualAmountCents: -100, movements: [], paymentMethod: .sgdAccount), accountIDs: [bank])
        }
        let malformed = record(actual: -100, movements: [.init(accountID: UUID(), deltaCents: -100)])
        #expect(throws: (any Error).self) {
            try FinancialEngine.calculate(accounts: [account(bank)], transactions: [malformed])
        }
    }

    @Test func RMBRequiresPersonalSpendingWithoutManagedAccountMovements() throws {
        try FinancialEngine.validate(TransactionFinancials(actualAmountCents: -580, movements: [], paymentMethod: .rmb), accountIDs: [bank])
        for values in [
            TransactionFinancials(actualAmountCents: 0, movements: [], paymentMethod: .rmb),
            TransactionFinancials(actualAmountCents: 580, movements: [], paymentMethod: .rmb),
            TransactionFinancials(actualAmountCents: -580, movements: [.init(accountID: bank, deltaCents: -580)], paymentMethod: .rmb)
        ] {
            #expect(throws: (any Error).self) { try FinancialEngine.validate(values, accountIDs: [bank]) }
        }
    }

    @Test func duplicateTransactionAndAccountIdentityCannotDoubleCount() throws {
        let transaction = record(actual: -580, movements: [.init(accountID: bank, deltaCents: -580)])
        #expect(throws: (any Error).self) {
            try FinancialEngine.calculate(accounts: [account(bank)], transactions: [transaction, transaction])
        }
        #expect(throws: (any Error).self) {
            try FinancialEngine.calculate(accounts: [account(bank), account(bank)], transactions: [])
        }
    }

    @Test func integerSumsAreExactAcrossCancellationAndInputOrder() throws {
        let cases: [([Int64], Int64)] = [
            ([], 0), ([0], 0), ([Int64.max], Int64.max), ([Int64.min], Int64.min),
            ([Int64.max, 1, -1], Int64.max), ([Int64.min, -1, 1], Int64.min),
            ([Int64.max, Int64.max, -Int64.max], Int64.max),
            ([Int64.min, Int64.min, Int64.max, Int64.max], -2),
            ([9_007_199_254_740_993, 1, -2], 9_007_199_254_740_992)
        ]
        for (values, expected) in cases {
            #expect(try FinancialEngine.checkedSum(values) == expected)
            #expect(try FinancialEngine.checkedSum(Array(values.reversed())) == expected)
            #expect(try FinancialEngine.checkedSum(values.sorted()) == expected)
            #expect(try FinancialEngine.checkedSum(values.sorted(by: >)) == expected)
        }
    }

    @Test func integerOverflowAndUnrepresentableExpenseMagnitudeReturnErrors() throws {
        let overflowSums: [[Int64]] = [[Int64.max, 1], [Int64.min, -1], [Int64.max, Int64.max]]
        for values in overflowSums {
            #expect(throws: (any Error).self) { try FinancialEngine.checkedSum(values) }
        }
        for transactions in [
            [record(actual: Int64.min)],
            [record(actual: -Int64.max), record(actual: -1)],
            [record(actual: Int64.max), record(actual: 1)]
        ] {
            #expect(throws: (any Error).self) {
                try FinancialEngine.calculate(accounts: [], transactions: transactions)
            }
        }
        let balanceCases: [(Int64, Int64)] = [(Int64.max, 1), (Int64.min, -1)]
        for (opening, delta) in balanceCases {
            #expect(throws: (any Error).self) {
                try FinancialEngine.calculate(accounts: [account(bank, opening: opening)], transactions: [
                    record(actual: 0, movements: [.init(accountID: bank, deltaCents: delta)])
                ])
            }
        }
    }

    @Test func openingBalancesParticipateInExactSumWithoutOrderDependentOverflow() throws {
        let transactions = [
            record(actual: 0, movements: [.init(accountID: bank, deltaCents: 1)]),
            record(actual: 0, movements: [.init(accountID: bank, deltaCents: -1)])
        ]
        for records in [transactions, Array(transactions.reversed())] {
            let result = try FinancialEngine.calculate(accounts: [account(bank, opening: Int64.max)], transactions: records)
            #expect(result.balances[bank] == Int64.max)
        }
        let empty = try FinancialEngine.calculate(accounts: [account(bank, opening: Int64.min), account(cash, opening: Int64.max)], transactions: [])
        #expect(empty.balances == [bank: Int64.min, cash: Int64.max])
        #expect(empty.incomeCents == 0)
        #expect(empty.expenseCents == 0)
    }

    @Test func repeatedCalculationDoesNotAccumulateIntoOpeningBalance() throws {
        let accounts = [account(bank)]
        let transactions = [record(actual: -580, movements: [.init(accountID: bank, deltaCents: -580)])]
        for _ in 0..<100 {
            let result = try FinancialEngine.calculate(accounts: accounts, transactions: transactions)
            #expect(result.balances[bank] == 9_420)
            #expect(result.expenseCents == 580)
            #expect(accounts[0].initialBalanceCents == 10_000)
        }
    }
}
