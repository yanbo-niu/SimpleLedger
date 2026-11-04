import Foundation
import Testing
@testable import SimpleLedger

/// Fixed identities, integer-only inputs and independently worked expectations.
/// These tests exercise the calculation boundary; candidate publication remains
/// outside Stage 17 and is not represented by these value fixtures.
@MainActor
struct FinancialIntegrityEngineTests {
    private let bank = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let cash = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let transport = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    private func identity(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", index))!
    }

    private func record(
        _ index: Int, actual: Int64, movements: [AccountMovement] = [],
        method: PaymentMethod? = nil, approved: Bool = true
    ) -> FinancialRecord {
        FinancialRecord(id: identity(index), financials: TransactionFinancials(
            actualAmountCents: actual, movements: movements, paymentMethod: method
        ), isApproved: approved)
    }

    private func permutations(_ values: [Int64]) -> [[Int64]] {
        guard !values.isEmpty else { return [[]] }
        return values.indices.flatMap { index in
            var rest = values
            let first = rest.remove(at: index)
            return permutations(rest).map { [first] + $0 }
        }
    }

    @Test func completeLivingExpenseMatrixKeepsBothFinancialLayersIndependent() throws {
        let accounts = [
            FinancialAccount(id: bank, initialBalanceCents: 100_000),
            FinancialAccount(id: cash, initialBalanceCents: 2_000),
            FinancialAccount(id: transport, initialBalanceCents: 500)
        ]
        let entries = [
            record(1, actual: -580, movements: [.init(accountID: bank, deltaCents: -580)], method: .sgdAccount),
            record(2, actual: -200, movements: [.init(accountID: cash, deltaCents: -200)], method: .sgdAccount),
            record(3, actual: -800, method: .rmb),
            record(4, actual: -580),
            record(5, actual: 50_000, movements: [.init(accountID: bank, deltaCents: 50_000)], method: .sgdAccount),
            // Non-personal payment and SGD received in exchange for RMB.
            record(6, actual: 0, movements: [.init(accountID: bank, deltaCents: -1_200)]),
            record(7, actual: 0, movements: [.init(accountID: bank, deltaCents: 10_000)]),
            record(8, actual: 0, movements: [.init(accountID: bank, deltaCents: -5_000), .init(accountID: cash, deltaCents: 5_000)]),
            record(9, actual: 0, movements: [.init(accountID: bank, deltaCents: -2_000), .init(accountID: transport, deltaCents: 2_000)]),
            // A refund follows the specified positive-actual rule.
            record(10, actual: 2_000, movements: [.init(accountID: bank, deltaCents: 2_000)]),
            record(11, actual: -1_000, movements: [.init(accountID: bank, deltaCents: -2_000)]),
            record(12, actual: 0, movements: [.init(accountID: bank, deltaCents: 1_000)]),
            record(13, actual: 0, movements: [.init(accountID: cash, deltaCents: -123)])
        ]
        let expected = FinancialCalculation(
            balances: [bank: 152_220, cash: 6_677, transport: 2_500],
            incomeCents: 52_000, expenseCents: 3_160, netCents: 48_840,
            excludedTransactionIDs: []
        )
        // Every possible first entry plus reverse order: no insertion-order
        // assumption, no mutation of opening balances, no incremental double debit.
        for offset in entries.indices {
            let rotated = Array(entries[offset...] + entries[..<offset])
            #expect(try FinancialEngine.calculate(accounts: accounts, transactions: rotated) == expected)
            #expect(try FinancialEngine.calculate(accounts: Array(accounts.reversed()), transactions: Array(rotated.reversed())) == expected)
        }
        #expect(accounts.map(\.initialBalanceCents) == [100_000, 2_000, 500])
    }

    @Test func changingOnlyActualNeverChangesBalancesAndChangingOnlyMovementsNeverChangesPersonalTotals() throws {
        let accounts = [FinancialAccount(id: bank, initialBalanceCents: 10_000)]
        let before = try FinancialEngine.calculate(accounts: accounts, transactions: [
            record(1, actual: -1_000, movements: [.init(accountID: bank, deltaCents: -2_000)])
        ])
        let actualEdit = try FinancialEngine.calculate(accounts: accounts, transactions: [
            record(1, actual: -1_500, movements: [.init(accountID: bank, deltaCents: -2_000)])
        ])
        #expect(before.balances == actualEdit.balances)
        #expect(actualEdit.expenseCents == 1_500)
        #expect(actualEdit.netCents == -1_500)
        let movementEdit = try FinancialEngine.calculate(accounts: accounts, transactions: [
            record(1, actual: -1_000, movements: [.init(accountID: bank, deltaCents: 700)])
        ])
        #expect(movementEdit.balances == [bank: 10_700])
        #expect(movementEdit.incomeCents == before.incomeCents)
        #expect(movementEdit.expenseCents == before.expenseCents)
        #expect(movementEdit.netCents == before.netCents)
    }

    @Test func maximumInternalTransferConservesBalancesWithoutPersonalTotals() throws {
        let values = TransactionFinancials(actualAmountCents: 0, movements: [
            .init(accountID: bank, deltaCents: -Int64.max),
            .init(accountID: cash, deltaCents: Int64.max)
        ], paymentMethod: .sgdAccount)
        try SpecialFinancialValidation.validate(values, type: .internalTransfer)
        let result = try FinancialEngine.calculate(accounts: [
            .init(id: bank, initialBalanceCents: Int64.max),
            .init(id: cash, initialBalanceCents: 0)
        ], transactions: [.init(id: identity(1), financials: values, isApproved: true)])
        #expect(result.balances == [bank: 0, cash: Int64.max])
        #expect(result.incomeCents == 0)
        #expect(result.expenseCents == 0)
        #expect(result.netCents == 0)
    }

    @Test func exhaustiveSmallIntegerSumsAgreeWithBoundedIndependentArithmetic() throws {
        let domain: [Int64] = [-101, -1, 0, 1, 99]
        for first in domain {
            for second in domain {
                for third in domain {
                    for fourth in domain {
                        // These bounded literals cannot overflow, so ordinary
                        // arithmetic supplies an independent oracle for all 625 tuples.
                        let expected = first + second + third + fourth
                        #expect(try FinancialEngine.checkedSum([first, second, third, fourth]) == expected)
                    }
                }
            }
        }
    }

    @Test func everyExtremeCancellationPermutationHasTheSameExactResult() throws {
        let cases: [([Int64], Int64)] = [
            ([Int64.min, Int64.min, Int64.max, Int64.max, 1], -1),
            ([Int64.max, Int64.max, Int64.min, 1], Int64.max),
            ([Int64.min, Int64.min, Int64.max, 1], Int64.min),
            ([Int64.min, Int64.max, 1, 0], 0),
            ([9_007_199_254_740_993, -9_007_199_254_740_992, 100, -99], 2)
        ]
        for (values, expected) in cases {
            for ordering in permutations(values) {
                #expect(try FinancialEngine.checkedSum(ordering) == expected)
            }
        }
    }

    @Test func trueOverflowIsRejectedInEveryOrderingRatherThanWrappedOrTruncated() throws {
        let cases: [[Int64]] = [
            [Int64.max, Int64.max, -1], [Int64.min, Int64.min, 1],
            [Int64.max, 2, -1], [Int64.min, -2, 1]
        ]
        for values in cases {
            for ordering in permutations(values) {
                #expect(throws: FinancialError.overflow) { try FinancialEngine.checkedSum(ordering) }
            }
        }
    }

    @Test func grossPersonalTotalsCannotHideOverflowBehindAnOffsettingNet() throws {
        for entries in [
            [record(1, actual: Int64.max), record(2, actual: 1), record(3, actual: -1)],
            [record(1, actual: -Int64.max), record(2, actual: -1), record(3, actual: 1)]
        ] {
            #expect(throws: FinancialError.overflow) {
                try FinancialEngine.calculate(accounts: [], transactions: entries)
            }
        }
    }

    @Test func oneOverflowingAccountFailsTheEntireCalculationEvenWhenAnotherAccountOffsetsIt() throws {
        let accounts: [FinancialAccount] = [
            .init(id: bank, initialBalanceCents: Int64.max),
            .init(id: cash, initialBalanceCents: Int64.min)
        ]
        let entry = record(1, actual: 0, movements: [
            .init(accountID: bank, deltaCents: 1), .init(accountID: cash, deltaCents: -1)
        ])
        #expect(throws: FinancialError.overflow) {
            try FinancialEngine.calculate(accounts: accounts, transactions: [entry])
        }
    }

    @Test func excludedMalformedValuesCannotChangeAnyFinancialOutput() throws {
        let approved = record(1, actual: -100)
        let pending = record(2, actual: Int64.min, movements: [
            .init(accountID: bank, deltaCents: Int64.max),
            .init(accountID: bank, deltaCents: Int64.max)
        ], method: .rmb, approved: false)
        let unknown = FinancialRecord(id: identity(3), financials: nil, isApproved: false)
        let result = try FinancialEngine.calculate(accounts: [], transactions: [pending, approved, unknown])
        #expect(result == FinancialCalculation(balances: [:], incomeCents: 0,
                                              expenseCents: 100, netCents: -100,
                                              excludedTransactionIDs: [pending.id, unknown.id]))
    }

    @Test func duplicateIdentityIsRejectedEvenWhenDuplicateValuesOrApprovalDisagree() throws {
        let entries = [record(1, actual: -100), record(1, actual: 900, approved: false)]
        #expect(throws: FinancialError.duplicateIdentity) {
            try FinancialEngine.calculate(accounts: [], transactions: entries)
        }
        #expect(throws: FinancialError.duplicateIdentity) {
            try FinancialEngine.calculate(accounts: [
                .init(id: bank, initialBalanceCents: 100),
                .init(id: bank, initialBalanceCents: 200)
            ], transactions: [])
        }
    }

    @Test func invalidStructureAndMissingReferencesReportSpecificErrors() throws {
        let malformed: [(TransactionFinancials, FinancialError)] = [
            (.init(actualAmountCents: 0, movements: [
                .init(accountID: bank, deltaCents: -1), .init(accountID: bank, deltaCents: 1)
            ]), .invalidMovements),
            (.init(actualAmountCents: 0, movements: [
                .init(accountID: bank, deltaCents: 1), .init(accountID: cash, deltaCents: 1),
                .init(accountID: transport, deltaCents: -2)
            ]), .invalidMovements),
            (.init(actualAmountCents: -1, movements: [], paymentMethod: .sgdAccount), .invalidPaymentMethod),
            (.init(actualAmountCents: -1, movements: [.init(accountID: bank, deltaCents: 0)], paymentMethod: .rmb), .invalidPaymentMethod),
            (.init(actualAmountCents: -1, movements: [.init(accountID: transport, deltaCents: -1)]), .accountNotFound)
        ]
        for (values, error) in malformed {
            #expect(throws: error) { try FinancialEngine.validate(values, accountIDs: [bank, cash]) }
        }
        #expect(throws: FinancialError.incompleteRecord) {
            try FinancialEngine.calculate(accounts: [], transactions: [
                .init(id: identity(1), financials: nil, isApproved: true)
            ])
        }
    }

    @Test func exactSignedDecimalRoundTripsIncludeBothIntegerLimitsAndBeyondFloatingPrecision() throws {
        let cents: [Int64] = [
            Int64.min, Int64.min + 1, -9_007_199_254_740_993, -101, -100, -99, -1,
            0, 1, 99, 100, 101, 9_007_199_254_740_993, Int64.max - 1, Int64.max
        ]
        for value in cents {
            #expect(try SGDAmount.parseSigned(SGDAmount.formatted(value)) == value)
        }
        #expect(try SGDAmount.parseSigned("  +0005.80\n") == 580)
        #expect(try SGDAmount.parseSigned("-0000.00") == 0)
        #expect(try SGDAmount.parseSigned("-92233720368547758.08") == Int64.min)
        #expect(try SGDAmount.parse("00092233720368547758.07") == Int64.max)
    }

    @Test func invalidSignedAmountsRejectAmbiguousNotationAndRangeOverflow() throws {
        for text in ["", "+", "-", "--1", "+-1", "1e2", "NaN", "Infinity", "1,00", "S$1",
                     "١.٢", "５.８", "1\n2", "1.001", ".01", "1.", "1..0"] {
            #expect(throws: ManualTransactionError.self) { try SGDAmount.parseSigned(text) }
        }
        for text in ["92233720368547758.08", "-92233720368547758.09", String(repeating: "9", count: 100)] {
            #expect(throws: ManualTransactionError.self) { try SGDAmount.parseSigned(text) }
        }
    }
}
