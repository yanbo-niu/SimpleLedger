import Foundation
import SwiftData

/// One earlier CSV import that still has records in the ledger.
struct LedgerCSVImportBatch: Identifiable, Equatable {
    let id: UUID
    let count: Int
    let firstDate: Date
    let lastDate: Date
    /// An instant, not a ledger day.
    let importedAt: Date
    /// Records the user changed after importing them.
    let editedCount: Int
}

/// 3.6 (用户批准 2026-12-22): undo a whole import. Only records carrying the
/// batch's ID are touched. Imported records never move a balance, so removing
/// them changes totals only.
enum LedgerCSVImportBatches {
    static func load(in container: ModelContainer) throws -> [LedgerCSVImportBatch] {
        let rows = try ModelContext(container).fetch(
            FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.importBatchID != nil }))
        return Dictionary(grouping: rows, by: { $0.importBatchID! }).map { id, rows in
            let dates = rows.map(\.transactionDate)
            return LedgerCSVImportBatch(
                id: id, count: rows.count, firstDate: dates.min()!, lastDate: dates.max()!,
                importedAt: rows.map(\.createdAt).min()!,
                // Writing the record itself takes a moment; an edit comes later than that.
                editedCount: rows.filter { $0.modifiedAt.timeIntervalSince($0.createdAt) > 1 }.count)
        }.sorted { ($0.importedAt, $0.id.uuidString) > ($1.importedAt, $1.id.uuidString) }
    }

    /// Deletes the batch the user confirmed, all or nothing. A batch that no
    /// longer looks the way it was confirmed is refused.
    static func undo(_ batch: LedgerCSVImportBatch, in container: ModelContainer,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        guard try load(in: container).contains(batch) else { throw LedgerBatchDeletionError.recordsChanged }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let id: UUID? = batch.id
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.importBatchID == id }))
        try FinancialLedgerReader.validateLedger(excluding: Set(rows.map(\.id)), in: context)
        do {
            for row in rows { context.delete(row) }
            try persist(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
