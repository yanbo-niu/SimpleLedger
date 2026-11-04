import Foundation
import Observation
import SwiftData

/// Memory-only, byte-exact comparison of every stored business field. This is
/// not CSV content and is never written into the exported file or a log.
/// modifiedAt alone is insufficient: legacy/source writes may preserve it.
struct ExportedTransactionVersion: Equatable {
    private let data: Data

    init(_ row: LedgerTransaction) throws {
        func date(_ value: Date?) -> String? {
            value.map { String($0.timeIntervalSinceReferenceDate.bitPattern) }
        }
        let fields: [String?] = [
            row.id.uuidString, date(row.transactionDate), row.type.rawValue, row.category?.rawValue,
            row.transactionDescription, row.merchantOrLocation, String(row.amountCents),
            row.actualAmountCents.map { String($0) }, row.movement1AccountID?.uuidString,
            row.movement1DeltaCents.map { String($0) }, row.movement2AccountID?.uuidString,
            row.movement2DeltaCents.map { String($0) }, row.paymentMethodRawValue,
            row.financialStateRawValue, row.financialVersion.map { String($0) }, row.financialReviewReason,
            row.sourceAccountID?.uuidString, row.destinationAccountID?.uuidString, row.notes,
            row.originalInput, row.sourceRawEntryID?.uuidString, row.sourceRawEntryText,
            date(row.sourceRawEntryCreatedAt), row.aiProcessingStatus.rawValue,
            row.reviewStatus.rawValue, row.settlementStatus?.rawValue, date(row.createdAt), date(row.modifiedAt)
        ]
        data = try JSONEncoder().encode(fields)
    }
}

struct ExportDeletionConfirmation: Identifiable {
    let id = UUID()
    fileprivate let transactionIDs: Set<UUID>
    let missingCount: Int
    var count: Int { transactionIDs.count }
}

struct ExportDeletionResult: Equatable {
    let deletedCount: Int
    let missingCount: Int
}

enum ExportDeletionError: LocalizedError, Equatable {
    case confirmationRequired
    case recordsChanged
    case calculationFailed
    case persistenceUncertain

    var errorDescription: String? {
        switch self {
        case .confirmationRequired:
            "本次删除确认已失效，未执行删除。请重新导出并确认文件已保存。"
        case .recordsChanged:
            "本次导出的账目已发生变化，未执行删除。请重新导出并核对文件。"
        case .calculationFailed:
            "删除后的账目无法安全核算，未执行删除。请先核对账目与账户。"
        case .persistenceUncertain:
            "未能确认删除结果，本次操作已停止。请返回账本核对；如仍需删除，请重新导出并确认。"
        }
    }
}

/// Authority belongs only to this export session. No persisted authorization,
/// automatic retry, date-based deletion query, or cross-session replay exists.
@MainActor
@Observable
final class ExportDeletionSession {
    enum Phase { case exporting, exported, confirming, finished }
    let id = UUID()
    let snapshot: LedgerCSVSnapshot
    private(set) var phase = Phase.exporting
    private(set) var fileSavedConfirmed = false
    private(set) var confirmation: ExportDeletionConfirmation?
    private let persist: (ModelContext) throws -> Void

    init(snapshot: LedgerCSVSnapshot, persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.snapshot = snapshot
        self.persist = persist
    }

    func exportCompleted() {
        guard phase == .exporting else { return }
        phase = .exported // The system callback is NOT the user's file confirmation.
    }

    func setFileSavedConfirmed(_ confirmed: Bool) {
        guard phase == .exported || phase == .confirming else { return }
        confirmation = nil
        phase = .exported
        fileSavedConfirmed = confirmed
    }

    func cancel() {
        phase = .finished
        confirmation = nil
        fileSavedConfirmed = false
    }

    /// Cancelling a destructive dialog/backgrounding requires the saved-file
    /// attestation again. It cannot leave an executable confirmation behind.
    func cancelConfirmation() {
        setFileSavedConfirmed(false)
    }

    func prepareDeletion(in container: ModelContainer) throws -> ExportDeletionConfirmation {
        guard phase == .exported, fileSavedConfirmed else {
            throw ExportDeletionError.confirmationRequired
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let rows = try exportedRows(in: context)
            let request = ExportDeletionConfirmation(transactionIDs: Set(rows.map(\.id)),
                missingCount: snapshot.transactionIDs.count - rows.count)
            confirmation = request
            phase = .confirming
            return request
        } catch {
            cancel()
            throw ExportDeletionError.recordsChanged
        }
    }

    /// Only the additional destructive button supplies this exact dialog ID.
    /// Consume authority BEFORE any writes, including failed/recursive attempts.
    func delete(confirmationID: UUID, in container: ModelContainer) throws -> ExportDeletionResult {
        guard phase == .confirming, fileSavedConfirmed,
              let request = confirmation, request.id == confirmationID else {
            throw ExportDeletionError.confirmationRequired
        }
        cancel()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var attemptedSave = false
        do {
            let rows = try exportedRows(in: context)
            guard Set(rows.map(\.id)) == request.transactionIDs else {
                throw ExportDeletionError.recordsChanged
            }
            guard !rows.isEmpty else {
                return ExportDeletionResult(deletedCount: 0, missingCount: request.missingCount)
            }
            // This whole-ledger read is solely a post-deletion calculation;
            // selection above is exclusively the immutable exported UUID set.
            do { try validateRemainingLedger(excluding: request.transactionIDs, in: context) }
            catch { throw ExportDeletionError.calculationFailed }
            for row in rows { context.delete(row) }
            attemptedSave = true
            try persist(context) // All deletions commit together, once.
            return ExportDeletionResult(deletedCount: rows.count, missingCount: request.missingCount)
        } catch {
            context.rollback()
            if attemptedSave {
                // A provider may commit then lose its return. Observe durable
                // absence using a fresh context; never blindly repeat deletion.
                if (try? allAbsent(request.transactionIDs, in: container)) == true {
                    return ExportDeletionResult(deletedCount: request.count, missingCount: request.missingCount)
                }
                throw ExportDeletionError.persistenceUncertain
            }
            if let known = error as? ExportDeletionError { throw known }
            throw ExportDeletionError.recordsChanged
        }
    }

    private func exportedRows(in context: ModelContext) throws -> [LedgerTransaction] {
        let ids = Set(snapshot.transactionIDs)
        guard ids.count == snapshot.transactionIDs.count, ids == Set(snapshot.deletionVersions.keys) else {
            throw ExportDeletionError.recordsChanged
        }
        var rows: [LedgerTransaction] = []
        for id in snapshot.transactionIDs {
            let matches = try context.fetch(query(id))
            guard matches.count <= 1 else { throw ExportDeletionError.recordsChanged }
            guard let row = matches.first else { continue }
            guard try ExportedTransactionVersion(row) == snapshot.deletionVersions[id] else {
                throw ExportDeletionError.recordsChanged
            }
            rows.append(row)
        }
        return rows
    }

    private func query(_ id: UUID) -> FetchDescriptor<LedgerTransaction> {
        var query = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        query.includePendingChanges = false
        return query
    }

    private func allAbsent(_ ids: Set<UUID>, in container: ModelContainer) throws -> Bool {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for id in ids where try !context.fetch(query(id)).isEmpty { return false }
        return true
    }

    private func validateRemainingLedger(excluding ids: Set<UUID>, in context: ModelContext) throws {
        var query = FetchDescriptor<SGDAccount>()
        query.includePendingChanges = false
        let accounts = try context.fetch(query).map {
            FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents)
        }
        let remaining = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { !ids.contains($0.id) }.map { row in
                let approved = FinancialLedgerReader.isApproved(row)
                return FinancialRecord(id: row.id, financials: approved ? try row.readFinancials() : nil,
                                       isApproved: approved)
            }
        _ = try FinancialEngine.calculate(accounts: accounts, transactions: remaining)
    }
}
