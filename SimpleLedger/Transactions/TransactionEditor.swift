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
        case .notFound: "这条记录已不存在，请关闭后刷新列表。"
        case .unsupportedType: "目前仅支持编辑个人支出和个人收入。"
        case .saveFailed: "保存修改失败，输入内容已保留，请重试。"
        case .deleteFailed: "删除失败，记录尚未删除，请重试。"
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
            guard transaction.type == .personalExpense || transaction.type == .personalIncome else {
                throw TransactionEditError.unsupportedType
            }
            try draft.validateAccountSelection(in: context)
            let accountIDs = try draft.accountIDsForEditing(transaction, in: context)
            try draft.apply(to: transaction, accountIDs: accountIDs)
            transaction.modifiedAt = .now
            try persist(context)
            isCompleted = true
            return true
        } catch {
            context.rollback()
            if let validation = error as? ManualTransactionError { throw validation }
            if let editError = error as? TransactionEditError { throw editError }
            if let financialError = error as? FinancialError { throw financialError }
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
            context.delete(transaction)
            try persist(context)
            isCompleted = true
            return true
        } catch {
            context.rollback()
            if let editError = error as? TransactionEditError { throw editError }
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
