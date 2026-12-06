import Foundation
import Observation
import SwiftData

enum TransactionEditError: LocalizedError {
    case notFound
    case unsupportedType
    case saveFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "该交易已不存在，请返回后刷新列表。")
        case .unsupportedType: String(localized: "该旧交易的收支性质尚未确定，暂不支持在此编辑。")
        case .saveFailed: String(localized: "保存修改失败，输入内容已保留，请重试。")
        case .deleteFailed: String(localized: "删除失败，记录尚未删除，请重试。")
        }
    }
}

/// One editing session, with isolated writes and explicit save/rollback.
@MainActor
@Observable
final class TransactionEditor {
    private(set) var isSaving = false
    private(set) var isCompleted = false
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func update(id: UUID, draft: ManualTransactionDraft, in container: ModelContainer) throws -> Bool {
        guard !isSaving, !isCompleted else { return false }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let transaction = try find(id: id, in: context)
            guard ManualTransactionDraft.canEditFinancials(transaction) else {
                throw TransactionEditError.unsupportedType
            }
            let (draft, newLines) = try ManualLinePreparation.prepare(draft, in: context)
            let accountIDs = try draft.accountIDsForEditing(transaction, in: context).union(newLines.keys)
            try draft.validateLineCurrencies(in: context, pending: newLines.mapValues { $0.currency })
            try draft.apply(to: transaction, accountIDs: accountIDs)
            transaction.modifiedAt = .now
            try BalanceGuard.check(container, action: String(localized: "保存修改"), removing: [id],
                                   adding: [FinancialLedgerReader.record(transaction)],
                                   openings: newLines.mapValues { _ in 0 }, newLines: newLines)
            try persist(context)
            isCompleted = true
            return true
        } catch {
            context.rollback()
            if let validation = error as? ManualTransactionError { throw validation }
            if let editError = error as? TransactionEditError { throw editError }
            if let financialError = error as? FinancialError { throw financialError }
            if let balance = error as? BalanceGuardError { throw balance }
            throw TransactionEditError.saveFailed
        }
    }

    func delete(id: UUID, in container: ModelContainer) throws -> Bool {
        guard !isSaving, !isCompleted else { return false }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let transaction = try find(id: id, in: context)
            try BalanceGuard.check(container, action: transaction.type == .internalTransfer
                                   ? String(localized: "删除这笔兑换／转账") : String(localized: "删除这笔交易"), removing: [id])
            context.delete(transaction)
            try persist(context)
            isCompleted = true
            return true
        } catch {
            context.rollback()
            if let editError = error as? TransactionEditError { throw editError }
            if let balance = error as? BalanceGuardError { throw balance }
            throw TransactionEditError.deleteFailed
        }
    }

    private func find(id: UUID, in context: ModelContext) throws -> LedgerTransaction {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let transaction = try context.fetch(descriptor).first else {
            throw TransactionEditError.notFound
        }
        return transaction
    }
}
