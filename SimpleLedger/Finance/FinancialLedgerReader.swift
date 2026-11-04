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
    static func load(in container: ModelContainer) throws -> FinancialCalculation {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accounts = FetchDescriptor<SGDAccount>()
        accounts.includePendingChanges = false
        let accountValues = try context.fetch(accounts).map {
            FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents)
        }
        let transactions = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).map { record in
            let approved = isApproved(record)
            return FinancialRecord(id: record.id,
                                   financials: approved ? try record.readFinancials() : nil,
                                   isApproved: approved)
        }
        return try FinancialEngine.calculate(accounts: accountValues, transactions: transactions)
    }
}
