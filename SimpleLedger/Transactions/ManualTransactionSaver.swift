import Foundation
import Observation
import SwiftData

/// An explicit choice is required before replacing any legacy account references.
enum ManualAccountSelection: Codable, Hashable {
    case keepExisting
    case unspecified
    case account(UUID)
}

struct ManualTransactionDraft: Codable {
    var date = LedgerTransaction.transactionCalendar.startOfDay(for: .now)
    var type: TransactionType = .personalExpense
    var category: TransactionCategory = .meal
    var amountText = ""
    var description = ""
    var merchantOrLocation = ""
    var notes = ""
    var accountSelection: ManualAccountSelection = .unspecified
    private(set) var originalSourceAccountID: UUID?
    private(set) var originalDestinationAccountID: UUID?

    var categories: [TransactionCategory] {
        switch type {
        case .personalExpense: TransactionCategory.expenseCategories
        case .personalIncome: TransactionCategory.incomeCategories
        default: []
        }
    }

    /// A deliberate income/expense switch keeps a known, conventional single
    /// account selected in the new direction. Ambiguous legacy references stay
    /// untouched until the user explicitly replaces them with an account choice.
    mutating func moveKnownAccountWhenChangingType(
        from previousType: TransactionType,
        availableAccountIDs: Set<UUID>
    ) {
        guard accountSelection == .keepExisting else { return }
        let knownID: UUID?
        switch previousType {
        case .personalExpense where originalDestinationAccountID == nil:
            knownID = originalSourceAccountID
        case .personalIncome where originalSourceAccountID == nil:
            knownID = originalDestinationAccountID
        default:
            knownID = nil
        }
        if let knownID, availableAccountIDs.contains(knownID) {
            accountSelection = .account(knownID)
        }
    }

    func makeTransaction(id: UUID) throws -> LedgerTransaction {
        let values = try validatedValues()
        // Keep the full, untrimmed manual form as a structured input snapshot.
        let originalInput = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        let transaction = LedgerTransaction(
            id: id, transactionDate: date, type: type, category: category,
            transactionDescription: values.description,
            merchantOrLocation: optionalText(merchantOrLocation), amountCents: values.cents,
            notes: optionalText(notes), originalInput: originalInput
        )
        applyAccountSelection(to: transaction)
        return transaction
    }

    /// Validate before mutating; preserve identity, provenance and processing states.
    func apply(to transaction: LedgerTransaction) throws {
        let values = try validatedValues()
        transaction.transactionDate = date
        transaction.type = type
        transaction.category = category
        transaction.amountCents = values.cents
        transaction.transactionDescription = values.description
        transaction.merchantOrLocation = optionalText(merchantOrLocation)
        transaction.notes = optionalText(notes)
        applyAccountSelection(to: transaction)
    }

    func validateAccountSelection(in context: ModelContext) throws {
        guard case let .account(id) = accountSelection else { return }
        var descriptor = FetchDescriptor<SGDAccount>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = false
        guard try context.fetch(descriptor).first != nil else {
            throw ManualTransactionError.accountNotFound
        }
    }

    private func applyAccountSelection(to transaction: LedgerTransaction) {
        switch accountSelection {
        case .keepExisting:
            // Unknown, dual, or unusually directed legacy references remain intact.
            break
        case .unspecified:
            transaction.sourceAccountID = nil
            transaction.destinationAccountID = nil
        case let .account(id):
            transaction.sourceAccountID = type == .personalExpense ? id : nil
            transaction.destinationAccountID = type == .personalIncome ? id : nil
        }
    }

    private func validatedValues() throws -> (cents: Int64, description: String) {
        guard categories.contains(category) else {
            throw ManualTransactionError.invalidCategory
        }
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDescription.isEmpty else {
            throw ManualTransactionError.missingDescription
        }
        return (try SGDAmount.parse(amountText), trimmedDescription)
    }

    private func optionalText(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension ManualTransactionDraft {
    /// A value snapshot keeps cancelled or failed edits out of the live model.
    init(transaction: LedgerTransaction) {
        date = transaction.transactionDate
        type = transaction.type
        category = transaction.category ?? (type == .personalIncome ? .familyTransfer : .meal)
        amountText = SGDAmount.formatted(transaction.amountCents)
        description = transaction.transactionDescription
        merchantOrLocation = transaction.merchantOrLocation ?? ""
        notes = transaction.notes ?? ""
        originalSourceAccountID = transaction.sourceAccountID
        originalDestinationAccountID = transaction.destinationAccountID
        accountSelection = originalSourceAccountID == nil && originalDestinationAccountID == nil
            ? .unspecified : .keepExisting
    }
}

enum ManualTransactionError: LocalizedError {
    case invalidAmount
    case amountOutOfRange
    case missingDescription
    case invalidCategory
    case persistenceFailed
    case accountNotFound

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的 SGD 金额，最多保留两位小数。"
        case .amountOutOfRange: "金额超出可保存范围，请输入较小的金额。"
        case .missingDescription: "请填写交易描述。"
        case .invalidCategory: "请选择与个人支出或个人收入对应的分类。"
        case .persistenceFailed: "保存失败，输入内容已保留，请重试。"
        case .accountNotFound: "所选账户已不存在，请重新选择账户或改为未指定。"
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
        do {
            try draft.validateAccountSelection(in: context)
            context.insert(transaction)
            try persist(context)
            savedID = transactionID
            return transactionID
        } catch {
            context.rollback()
            if let validation = error as? ManualTransactionError { throw validation }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
