import Foundation
import SwiftData

enum FinancialLedgerReader {
    static func isApproved(_ record: LedgerTransaction) -> Bool {
        record.financialVersion == 1 && record.financialState == .approved
            && (record.reviewStatus == .notRequired || record.reviewStatus == .approved)
            && (record.aiProcessingStatus == .notRequested || record.aiProcessingStatus == .succeeded)
    }

    /// Read committed records into value snapshots. This method never migrates,
    /// saves, modifies opening balances, or includes another context's drafts.
    /// `recordedThrough` limits the input to formal records created at or before
    /// that moment (used for the "上次同步余额"); nil reads every record.
    static func load(in container: ModelContainer, recordedThrough cutoff: Date? = nil) throws -> FinancialCalculation {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accounts = FetchDescriptor<SGDAccount>()
        accounts.includePendingChanges = false
        let accountValues = try context.fetch(accounts).map {
            FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents)
        }
        let transactions = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { record in cutoff.map { record.createdAt <= $0 } ?? true }
            .map { record in
            let approved = isApproved(record)
            return FinancialRecord(id: record.id,
                                   financials: approved ? try record.readFinancials() : nil,
                                   isApproved: approved)
        }
        return try FinancialEngine.calculate(accounts: accountValues, transactions: transactions)
    }
}
