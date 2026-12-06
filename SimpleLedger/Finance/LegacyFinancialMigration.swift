import Foundation
import SwiftData

/// Adds the independent financial representation without rewriting the original
/// amount, account references, processing status, timestamps or provenance.
@MainActor
final class LegacyFinancialMigration {
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// The version is a durable per-record completion marker. A failed save
    /// rolls back this isolated context; a retry cannot duplicate movements.
    @discardableResult
    func migrate(in container: ModelContainer) throws -> Int {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var accounts = FetchDescriptor<SGDAccount>()
            accounts.includePendingChanges = false
            let accountIDs = Set(try context.fetch(accounts).map(\.id))
            var descriptor = FetchDescriptor<LedgerTransaction>()
            descriptor.includePendingChanges = false
            let transactions = try context.fetch(descriptor)
            var migrated = 0
            for transaction in transactions where transaction.financialVersion == nil {
                // A missing version alone does not prove this is an old-schema
                // record. Preserve partial/unknown new metadata without guessing
                // over it; the reader and ledger already exclude/flag this row.
                guard transaction.actualAmountCents == nil,
                      transaction.movement1AccountID == nil, transaction.movement1DeltaCents == nil,
                      transaction.movement2AccountID == nil, transaction.movement2DeltaCents == nil,
                      transaction.paymentMethodRawValue == nil,
                      transaction.financialStateRawValue == nil,
                      transaction.financialReviewReason == nil else { continue }
                if let values = Self.resolve(transaction, accountIDs: accountIDs) {
                    try FinancialEngine.validate(values, accountIDs: accountIDs)
                    try transaction.setFinancials(values, state: .approved)
                } else {
                    transaction.markFinancialReview(
                        AppText.stored("旧记录的金额、账户方向或确认状态无法可靠迁移，请核对后再计入。")
                    )
                }
                migrated += 1
            }
            if migrated > 0 { try persist(context) }
            return migrated
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Only the existing, unambiguous manual income/expense contract is mapped.
    /// Old AI success or a RawEntry link is never treated as user approval.
    /// Special legacy transactions remain reviewable in their original form.
    static func resolve(
        _ transaction: LedgerTransaction, accountIDs: Set<UUID>
    ) -> TransactionFinancials? {
        guard transaction.aiProcessingStatus == .notRequested,
              transaction.reviewStatus == .notRequired || transaction.reviewStatus == .approved,
              transaction.amountCents > 0 else { return nil }

        let actual: Int64
        let accountID: UUID?
        switch transaction.type {
        case .personalExpense:
            guard let category = transaction.category,
                  TransactionCategory.expenseCategories.contains(category),
                  transaction.destinationAccountID == nil else { return nil }
            // Positive legacy magnitudes are at most Int64.max, so negation
            // cannot encounter Int64.min or overflow.
            actual = -transaction.amountCents
            accountID = transaction.sourceAccountID
        case .personalIncome:
            guard let category = transaction.category,
                  TransactionCategory.incomeCategories.contains(category),
                  transaction.sourceAccountID == nil else { return nil }
            actual = transaction.amountCents
            accountID = transaction.destinationAccountID
        default:
            return nil
        }
        if let accountID {
            guard accountIDs.contains(accountID) else { return nil }
            return TransactionFinancials(
                actualAmountCents: actual,
                movements: [AccountMovement(accountID: accountID, deltaCents: actual)],
                paymentMethod: .sgdAccount
            )
        }
        return TransactionFinancials(actualAmountCents: actual, movements: [])
    }
}
