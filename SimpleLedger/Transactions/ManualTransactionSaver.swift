import Foundation
import Observation
import SwiftData

struct ManualTransactionDraft: Codable {
    var date = LedgerTransaction.transactionCalendar.startOfDay(for: .now)
    var type: TransactionType = .personalExpense
    var category: TransactionCategory = .meal
    var amountText = ""
    var description = ""
    var merchantOrLocation = ""
    var notes = ""

    var categories: [TransactionCategory] {
        switch type {
        case .personalExpense: TransactionCategory.expenseCategories
        case .personalIncome: TransactionCategory.incomeCategories
        default: []
        }
    }

    func makeTransaction(id: UUID) throws -> LedgerTransaction {
        guard categories.contains(category) else {
            throw ManualTransactionError.invalidCategory
        }
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDescription.isEmpty else {
            throw ManualTransactionError.missingDescription
        }
        let cents = try SGDAmount.parse(amountText)
        // Keep the full, untrimmed manual form as a structured input snapshot.
        let originalInput = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        return LedgerTransaction(
            id: id, transactionDate: date, type: type, category: category,
            transactionDescription: trimmedDescription,
            merchantOrLocation: optionalText(merchantOrLocation), amountCents: cents,
            notes: optionalText(notes), originalInput: originalInput
        )
    }

    private func optionalText(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum ManualTransactionError: LocalizedError {
    case invalidAmount
    case amountOutOfRange
    case missingDescription
    case invalidCategory
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的 SGD 金额，最多保留两位小数。"
        case .amountOutOfRange: "金额超出可保存范围，请输入较小的金额。"
        case .missingDescription: "请填写交易描述。"
        case .invalidCategory: "请选择与个人支出或个人收入对应的分类。"
        case .persistenceFailed: "保存失败，输入内容已保留，请重试。"
        }
    }
}

/// One instance per entry form. Synchronous main-actor writes plus a completion
/// guard prevent queued button taps from inserting the same draft twice.
@MainActor
@Observable
final class ManualTransactionSaver {
    private(set) var isSaving = false
    private(set) var savedID: UUID?
    private let transactionID = UUID()
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func save(_ draft: ManualTransactionDraft, in container: ModelContainer) throws -> UUID? {
        guard !isSaving, savedID == nil else { return nil }
        isSaving = true
        defer { isSaving = false }
        let transaction = try draft.makeTransaction(id: transactionID)

        // Reuse the application's container, but isolate this write so a failed
        // save cannot be autosaved later or roll back unrelated context changes.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.insert(transaction)
        do {
            try persist(context)
            savedID = transactionID
            return transactionID
        } catch {
            context.rollback()
            throw ManualTransactionError.persistenceFailed
        }
    }
}
