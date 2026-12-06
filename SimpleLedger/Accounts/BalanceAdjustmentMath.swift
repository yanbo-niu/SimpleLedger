import Foundation

/// Pure integer arithmetic for "填实际余额": difference = actual − current.
enum BalanceAdjustmentMath {
    static func difference(actual: Int64, current: Int64) throws -> Int64 {
        let (value, overflow) = actual.subtractingReportingOverflow(current)
        guard !overflow else { throw FinancialError.overflow }
        return value
    }

    /// The same draft the former swipe flow produced, with the computed change:
    /// a balance adjustment (actual personal amount 0) on exactly this account.
    static func draft(accountID: UUID, accountName: String, differenceCents: Int64,
                      notes: String, availableAccountIDs: Set<UUID>,
                      currency: String = CurrencyTable.legacyCode) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.currency = currency
        draft.type = .balanceAdjustment
        draft.prepareForTypeChange(from: .personalExpense, availableAccountIDs: availableAccountIDs)
        draft.description = String(localized: "\(accountName)余额调整")
        draft.notes = notes
        draft.movementDrafts = [ManualMovementDraft(accountID: accountID,
                                                    amountText: Money.formatted(differenceCents, currency: currency))]
        return draft
    }
}
