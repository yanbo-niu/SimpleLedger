import Foundation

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
            // 3.0 兑换／转账: both ends are typed by hand. Across currencies the
            // amounts differ; within one currency the gap is the fee. So the
            // two ends no longer need to add up to zero.
            // One end may still await its amount (待补充) but never both.
            let complete = values.movements.count == 2
                && values.movements.contains(where: { $0.deltaCents < 0 })
                && values.movements.contains(where: { $0.deltaCents > 0 })
            let oneAwaited = values.isAwaitingAmount && values.movements.count == 1
                && values.movements[0].deltaCents != 0
            guard values.actualAmountCents == 0, complete || oneAwaited else {
                throw ManualTransactionError.invalidTransfer
            }
        }
    }
}
