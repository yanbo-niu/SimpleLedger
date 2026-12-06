import Foundation

/// A payment channel is not an account. nil means the channel is unspecified.
nonisolated enum PaymentMethod: String, Codable, CaseIterable {
    case sgdAccount
    case rmb
}

enum FinancialState: String, Codable {
    case approved
    case needsReview
}

nonisolated struct AccountMovement: Codable, Equatable {
    let accountID: UUID
    let deltaCents: Int64
}

nonisolated struct TransactionFinancials: Codable, Equatable {
    let actualAmountCents: Int64
    /// Every movement with a known amount; these are the balance input.
    let movements: [AccountMovement]
    var paymentMethod: PaymentMethod? = nil
    /// 3.0: the cross-currency end (a bank card's actual charge in its primary
    /// currency, or one end of an exchange). When `movements` has no entry for
    /// this account the amount is still awaited (待补充) and moves no balance.
    var crossCurrencyAccountID: UUID? = nil

    /// The cross-currency end still has no amount.
    var isAwaitingAmount: Bool {
        guard let crossCurrencyAccountID else { return false }
        return !movements.contains { $0.accountID == crossCurrencyAccountID }
    }

    /// Accounts referenced, including an end still awaiting its amount.
    var referencedAccountIDs: [UUID] {
        movements.map(\.accountID) + (isAwaitingAmount ? [crossCurrencyAccountID!] : [])
    }
}

struct FinancialAccount: Equatable {
    let id: UUID
    let initialBalanceCents: Int64
}

/// Only the persistence boundary may attest that a formal record is approved.
/// RawEntry and pending candidates are deliberately not engine input types.
struct FinancialRecord: Equatable {
    let id: UUID
    let financials: TransactionFinancials?
    let isApproved: Bool
}

struct FinancialCalculation: Equatable {
    let balances: [UUID: Int64]
    let incomeCents: Int64
    let expenseCents: Int64
    let netCents: Int64
    let excludedTransactionIDs: Set<UUID>
}

enum FinancialError: LocalizedError, Equatable {
    case overflow
    case duplicateIdentity
    case invalidMovements
    case accountNotFound
    case invalidPaymentMethod
    case incompleteRecord

    var errorDescription: String? {
        switch self {
        case .overflow: String(localized: "金额合计超出可计算范围，请核对交易。")
        case .duplicateIdentity: String(localized: "发现重复的账户或交易标识，暂时无法计算余额。")
        case .invalidMovements: String(localized: "每笔交易最多关联两个不同的 SGD 账户，请核对账户变化。")
        case .accountNotFound: String(localized: "交易关联的 SGD 账户不存在，暂时无法计算余额。")
        case .invalidPaymentMethod: String(localized: "支付方式与实际收支或账户变化不一致，请核对。")
        case .incompleteRecord: String(localized: "交易信息尚未完整确认，暂时无法计算余额。")
        }
    }
}

/// Pure, deterministic integer calculations. No SwiftData writes or SwiftUI.
enum FinancialEngine {
    static func validateStructure(_ values: TransactionFinancials) throws {
        let referenced = values.referencedAccountIDs
        guard referenced.count <= 2, Set(referenced).count == referenced.count else {
            throw FinancialError.invalidMovements
        }
        if values.paymentMethod == .rmb {
            guard values.actualAmountCents < 0, values.movements.isEmpty else {
                throw FinancialError.invalidPaymentMethod
            }
        }
        if values.paymentMethod == .sgdAccount && referenced.isEmpty {
            throw FinancialError.invalidPaymentMethod
        }
    }

    static func validate(_ values: TransactionFinancials, accountIDs: Set<UUID>) throws {
        try validateStructure(values)
        guard values.referencedAccountIDs.allSatisfy({ accountIDs.contains($0) }) else {
            throw FinancialError.accountNotFound
        }
    }

    /// Cancel opposite signs before accumulating a same-sign remainder. Adding
    /// opposite signs cannot overflow. Thus representable final sums succeed
    /// regardless of input order, even for [Int64.max, 1, -1]. No wider or
    /// floating-point representation, saturation, or wrapping arithmetic is used.
    static func checkedSum(_ values: [Int64]) throws -> Int64 {
        let positive = values.filter { $0 > 0 }
        let negative = values.filter { $0 < 0 }
        var p = 0, n = 0
        var total: Int64 = 0
        while p < positive.count || n < negative.count {
            let value: Int64
            if n < negative.count && (total >= 0 || p == positive.count) {
                value = negative[n]
                n += 1
            } else {
                value = positive[p]
                p += 1
            }
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { throw FinancialError.overflow }
            total = next
        }
        return total
    }

    static func calculate(accounts: [FinancialAccount], transactions: [FinancialRecord]) throws -> FinancialCalculation {
        let accountIDs = Set(accounts.map(\.id))
        guard accountIDs.count == accounts.count,
              Set(transactions.map(\.id)).count == transactions.count else {
            throw FinancialError.duplicateIdentity
        }
        var changes = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, [$0.initialBalanceCents]) })
        var incomes: [Int64] = [], expenses: [Int64] = [], actuals: [Int64] = []
        var excluded: Set<UUID> = []
        for record in transactions {
            guard record.isApproved else {
                excluded.insert(record.id)
                continue
            }
            guard let values = record.financials else { throw FinancialError.incompleteRecord }
            try validate(values, accountIDs: accountIDs)
            let actual = values.actualAmountCents
            actuals.append(actual)
            if actual > 0 { incomes.append(actual) }
            if actual < 0 {
                let (magnitude, overflow) = Int64.zero.subtractingReportingOverflow(actual)
                guard !overflow else { throw FinancialError.overflow }
                expenses.append(magnitude)
            }
            for movement in values.movements {
                changes[movement.accountID, default: []].append(movement.deltaCents)
            }
        }
        // Throw on any invalid result; never return a partially computed balance.
        let balances = try changes.mapValues { try checkedSum($0) }
        return FinancialCalculation(
            balances: balances, incomeCents: try checkedSum(incomes),
            expenseCents: try checkedSum(expenses), netCents: try checkedSum(actuals),
            excludedTransactionIDs: excluded
        )
    }
}
