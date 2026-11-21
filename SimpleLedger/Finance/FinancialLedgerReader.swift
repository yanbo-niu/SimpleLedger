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
        let transactions = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { record in cutoff.map { record.createdAt <= $0 } ?? true }
            .map { try record($0) }
        return try FinancialEngine.calculate(accounts: accounts(in: context), transactions: transactions)
    }

    /// Engine input for one stored transaction. Financial values are decoded
    /// (and must be valid) only when the record is approved; otherwise the
    /// engine just lists it as excluded.
    static func record(_ row: LedgerTransaction) throws -> FinancialRecord {
        let approved = isApproved(row)
        guard approved else { return FinancialRecord(id: row.id, financials: nil, isApproved: false) }
        var values = try row.readFinancials()
        // 3.0 imported history: counted in totals, never in balances.
        if row.importBatchID != nil {
            values = TransactionFinancials(actualAmountCents: values.actualAmountCents, movements: [])
        }
        return FinancialRecord(id: row.id, financials: values, isApproved: true)
    }

    /// Committed SGD accounts (opening balances only) as engine input.
    static func accounts(in context: ModelContext) throws -> [FinancialAccount] {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        return try context.fetch(descriptor).map {
            FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents)
        }
    }

    /// Pre-check for deletions: the committed ledger without `excluded` rows
    /// must still calculate. Reads only; never narrows or widens the selection.
    static func validateLedger(excluding excluded: Set<UUID>, in context: ModelContext) throws {
        let remaining = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { !excluded.contains($0.id) }.map { try record($0) }
        _ = try FinancialEngine.calculate(accounts: accounts(in: context), transactions: remaining)
    }

    /// One committed row by stable ID.
    static func query(_ id: UUID) -> FetchDescriptor<LedgerTransaction> {
        var query = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        query.includePendingChanges = false
        return query
    }

    /// After a save whose result was lost: are all these rows durably gone?
    /// Uses a fresh context; never repeats the deletion.
    static func allAbsent(_ ids: some Sequence<UUID>, in container: ModelContainer) throws -> Bool {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for id in ids where try !context.fetch(query(id)).isEmpty { return false }
        return true
    }
}
