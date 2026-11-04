import Foundation
import Observation
import SwiftData

/// Selection is transient and contains stable transaction IDs, never row offsets.
struct LedgerBatchSelection {
    var selectedIDs: Set<UUID> = []
    private(set) var isSelecting = false

    mutating func begin() {
        selectedIDs.removeAll()
        isSelecting = true
    }

    mutating func cancel() {
        selectedIDs.removeAll()
        isSelecting = false
    }

    mutating func reconcile(eligibleIDs: Set<UUID>) {
        selectedIDs.formIntersection(eligibleIDs)
    }
}

struct LedgerBatchDeletionConfirmation: Identifiable {
    let id = UUID()
    let count: Int
}

enum LedgerBatchDeletionError: LocalizedError, Equatable {
    case confirmationRequired
    case recordsChanged
    case calculationFailed
    case persistenceUncertain

    var errorDescription: String? {
        switch self {
        case .confirmationRequired:
            "本次删除确认已失效，未执行删除。请重新选择并确认。"
        case .recordsChanged:
            "所选交易已变化、缺失或尚未批准，未执行删除。请刷新后重新选择。"
        case .calculationFailed:
            "删除后的账目无法安全核算，未执行删除。请先核对账目与账户。"
        case .persistenceUncertain:
            "未能确认删除结果，本次操作已停止。请核对刷新后的账本；如仍需删除，请重新选择并确认。"
        }
    }
}

/// A single destructive confirmation authorizes exactly one immutable selection.
/// Reuses the full stored-field version comparison from CSV deletion, but has
/// no export/file-save authority and never persists a pending deletion task.
@MainActor
@Observable
final class LedgerBatchDeletionSession {
    private enum Phase { case selected, confirming, finished }
    private var phase = Phase.selected
    private let versions: [UUID: ExportedTransactionVersion]
    private let persist: (ModelContext) throws -> Void
    private(set) var confirmation: LedgerBatchDeletionConfirmation?

    init(records: [LedgerTransaction], selectedIDs: Set<UUID>,
         persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws {
        let selected = records.filter { selectedIDs.contains($0.id) }
        guard !selectedIDs.isEmpty, selected.count == selectedIDs.count,
              Set(selected.map(\.id)) == selectedIDs,
              selected.allSatisfy({ Self.isEligible($0) }) else {
            throw LedgerBatchDeletionError.recordsChanged
        }
        versions = try Dictionary(uniqueKeysWithValues: selected.map {
            ($0.id, try ExportedTransactionVersion($0))
        })
        self.persist = persist
    }

    static func isEligible(_ row: LedgerTransaction) -> Bool {
        FinancialLedgerReader.isApproved(row) && (try? row.readFinancials()) != nil
    }

    func cancel() {
        confirmation = nil
        phase = .finished
    }

    /// Re-read committed rows before showing an exact count. A disappeared or
    /// edited selection is rejected as a whole, not silently narrowed.
    func prepareDeletion(in container: ModelContainer) throws -> LedgerBatchDeletionConfirmation {
        guard phase == .selected else { throw LedgerBatchDeletionError.confirmationRequired }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let rows = try selectedRows(in: context)
            let request = LedgerBatchDeletionConfirmation(count: rows.count)
            confirmation = request
            phase = .confirming
            return request
        } catch {
            cancel()
            throw LedgerBatchDeletionError.recordsChanged
        }
    }

    func delete(confirmationID: UUID, in container: ModelContainer) throws -> Int {
        guard phase == .confirming, let request = confirmation,
              request.id == confirmationID else {
            throw LedgerBatchDeletionError.confirmationRequired
        }
        // Consume before any read/write. Reentrant, queued and failed attempts
        // cannot reuse this dialog, and cancellation never calls persistence.
        cancel()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var attemptedSave = false
        do {
            let rows = try selectedRows(in: context)
            do { try validateRemainingLedger(in: context) }
            catch { throw LedgerBatchDeletionError.calculationFailed }
            for row in rows { context.delete(row) }
            attemptedSave = true
            try persist(context)
            return rows.count
        } catch {
            context.rollback()
            if attemptedSave {
                // Save may have committed before its return was lost. Observe
                // durable results; never retry the destructive write implicitly.
                if (try? allSelectedAbsent(in: container)) == true { return request.count }
                throw LedgerBatchDeletionError.persistenceUncertain
            }
            if let known = error as? LedgerBatchDeletionError { throw known }
            throw LedgerBatchDeletionError.recordsChanged
        }
    }

    private func selectedRows(in context: ModelContext) throws -> [LedgerTransaction] {
        var rows: [LedgerTransaction] = []
        for (id, version) in versions {
            let matches = try context.fetch(Self.query(id))
            guard matches.count == 1, let row = matches.first, Self.isEligible(row),
                  try ExportedTransactionVersion(row) == version else {
                throw LedgerBatchDeletionError.recordsChanged
            }
            rows.append(row)
        }
        return rows
    }

    private static func query(_ id: UUID) -> FetchDescriptor<LedgerTransaction> {
        var query = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        query.includePendingChanges = false
        return query
    }

    private func allSelectedAbsent(in container: ModelContainer) throws -> Bool {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for id in versions.keys where try !context.fetch(Self.query(id)).isEmpty { return false }
        return true
    }

    private func validateRemainingLedger(in context: ModelContext) throws {
        var query = FetchDescriptor<SGDAccount>()
        query.includePendingChanges = false
        let accounts = try context.fetch(query).map {
            FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents)
        }
        // Reading the remaining ledger is solely for calculation. The target
        // set above cannot grow to include newly inserted/unselected records.
        let remaining = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { versions[$0.id] == nil }.map { row in
                let approved = FinancialLedgerReader.isApproved(row)
                return FinancialRecord(id: row.id, financials: approved ? try row.readFinancials() : nil,
                                       isApproved: approved)
            }
        _ = try FinancialEngine.calculate(accounts: accounts, transactions: remaining)
        // No RawEntry, candidate, completion receipt, account, or historical
        // source ID is modified. Existing readers recompute from committed rows.
    }
}
