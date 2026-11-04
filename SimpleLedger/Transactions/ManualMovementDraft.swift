import Foundation

/// A transient editing row. Its identity is not a financial/account identity.
struct ManualMovementDraft: Codable, Identifiable, Equatable {
    var id = UUID()
    var accountID: UUID?
    var amountText = ""

    init(accountID: UUID? = nil, amountText: String = "") {
        self.accountID = accountID
        self.amountText = amountText
    }

    init(_ movement: AccountMovement) {
        accountID = movement.accountID
        amountText = SGDAmount.formatted(movement.deltaCents)
    }

    func movement() throws -> AccountMovement {
        guard let accountID else { throw ManualTransactionError.missingMovementAccount }
        return AccountMovement(accountID: accountID, deltaCents: try SGDAmount.parseSigned(amountText))
    }
}

/// Business rules are deliberately separate from the generic two-layer engine:
/// two independent movements are not necessarily an internal transfer.
enum SpecialFinancialValidation {
    static func validate(_ values: TransactionFinancials, type: TransactionType,
                         allowUnassignedNonPersonal: Bool = false) throws {
        try FinancialEngine.validateStructure(values)
        switch type {
        case .personalExpense, .personalIncome:
            guard (type == .personalExpense && values.actualAmountCents < 0)
                || (type == .personalIncome && values.actualAmountCents > 0) else {
                throw ManualTransactionError.invalidAmount
            }
        case .nonPersonalPayment:
            // Existing explicitly approved AI events may have an unspecified
            // optional account. Keep them editable without loosening new manual
            // entries' existing requirement for an explicit account movement.
            guard values.actualAmountCents == 0,
                  values.movements.count == 1 || (allowUnassignedNonPersonal && values.movements.isEmpty),
                  values.movements.first.map({ $0.deltaCents != 0 }) ?? true else {
                throw ManualTransactionError.invalidSpecialMovement
            }
        case .balanceAdjustment:
            guard values.actualAmountCents == 0, values.movements.count == 1,
                  values.movements[0].deltaCents != 0 else {
                throw ManualTransactionError.invalidSpecialMovement
            }
        case .internalTransfer:
            guard values.actualAmountCents == 0, values.movements.count == 2,
                  values.movements.contains(where: { $0.deltaCents < 0 }),
                  values.movements.contains(where: { $0.deltaCents > 0 }),
                  try FinancialEngine.checkedSum(values.movements.map(\.deltaCents)) == 0 else {
                throw ManualTransactionError.invalidTransfer
            }
        }
    }
}
