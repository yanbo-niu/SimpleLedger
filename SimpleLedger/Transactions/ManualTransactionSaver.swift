import Foundation
import Observation
import SwiftData

/// An explicit choice is required before replacing any legacy account references.
enum ManualAccountSelection: Codable, Hashable {
    case keepExisting
    case unspecified
    case account(UUID)
    case rmb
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
    private(set) var originalFinancials: TransactionFinancials?
    private(set) var financialReviewMessage: String?
    private(set) var preservesIndependentMovements = false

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
        guard accountSelection == .keepExisting, !preservesIndependentMovements else { return }
        // Changing direction does not explicitly choose a previously unknown
        // payment method. The save path still moves the same account correctly.
        if let originalFinancials, originalFinancials.paymentMethod == nil { return }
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
        let financials = try ordinaryFinancials(cents: values.cents, selection: accountSelection)
        try transaction.setFinancials(financials, state: .approved)
        return transaction
    }

    /// Validate before mutating; preserve identity, provenance and processing states.
    func apply(to transaction: LedgerTransaction, accountIDs: Set<UUID> = []) throws {
        let existing = try? transaction.readFinancials()
        if let existing, !Self.isOrdinary(existing, type: transaction.type, legacyAmount: transaction.amountCents) {
            // Stage 15 has no special transaction editor. A metadata-only edit
            // must not replace an intentional actual/delta difference with defaults.
            guard type == transaction.type,
                  amountText == Self.amountInput(existing.actualAmountCents),
                  accountSelection == .keepExisting else {
                throw ManualTransactionError.independentMovementsRequireReview
            }
            try validateCategoryAndDescription()
            applyMetadata(to: transaction)
            return
        }
        let values = try validatedValues()
        // Resolve BEFORE changing legacy type/amount, otherwise a type switch
        // could silently reinterpret an old unknown or backwards account reference.
        let baseline = existing ?? LegacyFinancialMigration.resolve(transaction, accountIDs: accountIDs)
        let selection: ManualAccountSelection
        if accountSelection == .keepExisting {
            if let baseline {
                if let movement = baseline.movements.first {
                    selection = .account(movement.accountID)
                } else {
                    selection = baseline.paymentMethod == .rmb ? .rmb : .unspecified
                }
            } else {
                applyMetadata(to: transaction)
                transaction.type = type
                transaction.amountCents = values.cents
                transaction.markFinancialReview("旧账户或财务含义尚未确认，保留原关联，未计入核算。")
                return
            }
        } else {
            selection = accountSelection
        }
        var financials = try ordinaryFinancials(cents: values.cents, selection: selection)
        if accountSelection == .keepExisting, let baseline {
            financials.paymentMethod = baseline.paymentMethod
        }
        try FinancialEngine.validate(financials, accountIDs: accountIDs)
        let canRemainApproved = (transaction.aiProcessingStatus == .notRequested
            || (transaction.financialState == .approved && transaction.aiProcessingStatus == .succeeded))
            && (transaction.reviewStatus == .notRequired || transaction.reviewStatus == .approved)
            && (transaction.financialState != .needsReview
                || (existing == nil && accountSelection != .keepExisting))
        applyMetadata(to: transaction)
        transaction.type = type
        transaction.amountCents = values.cents
        applyAccountSelection(to: transaction, selection: selection)
        if canRemainApproved {
            try transaction.setFinancials(financials, state: .approved)
        } else {
            // An ordinary edit is not an AI approval or a review-resolution flow.
            try transaction.setFinancials(financials, state: .needsReview)
            transaction.markFinancialReview("原记录尚未通过财务复核，本次修改未将其批准入账。")
        }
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

    /// Only callers with an explicit or conventional legacy account need an
    /// account query. An unspecified account is valid without inventing a row.
    func accountIDsForEditing(_ transaction: LedgerTransaction, in context: ModelContext) throws -> Set<UUID> {
        let hasMovements = (try? transaction.readFinancials().movements.isEmpty) == false
        let hasConventionalLegacyReference = (transaction.type == .personalExpense
            && transaction.sourceAccountID != nil && transaction.destinationAccountID == nil)
            || (transaction.type == .personalIncome
                && transaction.sourceAccountID == nil && transaction.destinationAccountID != nil)
        if case .account = accountSelection { return try Self.accountIDs(in: context) }
        guard accountSelection == .keepExisting && (hasMovements || hasConventionalLegacyReference) else { return [] }
        return try Self.accountIDs(in: context)
    }

    private static func accountIDs(in context: ModelContext) throws -> Set<UUID> {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        return Set(try context.fetch(descriptor).map(\.id))
    }

    /// The same value calculation drives the preview and the actual save path.
    /// A nil result means the existing financial meaning remains unresolved.
    func financialPreview(accountIDs: Set<UUID>) throws -> TransactionFinancials? {
        if preservesIndependentMovements { return originalFinancials }
        let cents = try SGDAmount.parse(amountText)
        if accountSelection != .keepExisting {
            let values = try ordinaryFinancials(cents: cents, selection: accountSelection)
            try FinancialEngine.validate(values, accountIDs: accountIDs)
            return values
        }
        guard let originalFinancials else { return nil }
        let selection: ManualAccountSelection
        if let movement = originalFinancials.movements.first {
            selection = .account(movement.accountID)
        } else {
            selection = originalFinancials.paymentMethod == .rmb ? .rmb : .unspecified
        }
        var values = try ordinaryFinancials(cents: cents, selection: selection)
        values.paymentMethod = originalFinancials.paymentMethod
        try FinancialEngine.validate(values, accountIDs: accountIDs)
        return values
    }

    private func ordinaryFinancials(cents: Int64, selection: ManualAccountSelection) throws -> TransactionFinancials {
        let actual = type == .personalExpense ? -cents : cents
        switch selection {
        case let .account(id):
            return TransactionFinancials(actualAmountCents: actual,
                movements: [AccountMovement(accountID: id, deltaCents: actual)], paymentMethod: .sgdAccount)
        case .unspecified:
            return TransactionFinancials(actualAmountCents: actual, movements: [])
        case .rmb:
            guard type == .personalExpense else { throw ManualTransactionError.invalidPaymentMethod }
            return TransactionFinancials(actualAmountCents: actual, movements: [], paymentMethod: .rmb)
        case .keepExisting:
            throw ManualTransactionError.accountNotFound
        }
    }

    private static func isOrdinary(_ values: TransactionFinancials, type: TransactionType, legacyAmount: Int64) -> Bool {
        guard (type == .personalExpense && values.actualAmountCents < 0)
            || (type == .personalIncome && values.actualAmountCents > 0) else { return false }
        guard legacyAmount > 0, values.actualAmountCents.magnitude == UInt64(legacyAmount) else { return false }
        if values.movements.isEmpty { return values.paymentMethod != .sgdAccount }
        return values.movements.count == 1 && (values.paymentMethod == nil || values.paymentMethod == .sgdAccount)
            && values.movements[0].deltaCents == values.actualAmountCents
    }

    private static func amountInput(_ cents: Int64) -> String {
        let text = SGDAmount.formatted(cents)
        return cents < 0 ? String(text.dropFirst()) : text
    }

    private func applyMetadata(to transaction: LedgerTransaction) {
        transaction.transactionDate = date
        transaction.category = category
        transaction.transactionDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        transaction.merchantOrLocation = optionalText(merchantOrLocation)
        transaction.notes = optionalText(notes)
    }

    private func applyAccountSelection(to transaction: LedgerTransaction, selection: ManualAccountSelection? = nil) {
        switch selection ?? accountSelection {
        case .keepExisting:
            // Unknown, dual, or unusually directed legacy references remain intact.
            break
        case .unspecified, .rmb:
            transaction.sourceAccountID = nil
            transaction.destinationAccountID = nil
        case let .account(id):
            transaction.sourceAccountID = type == .personalExpense ? id : nil
            transaction.destinationAccountID = type == .personalIncome ? id : nil
        }
    }

    private func validatedValues() throws -> (cents: Int64, description: String) {
        try validateCategoryAndDescription()
        return (try SGDAmount.parse(amountText), description.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func validateCategoryAndDescription() throws {
        guard categories.contains(category) else {
            throw ManualTransactionError.invalidCategory
        }
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDescription.isEmpty else {
            throw ManualTransactionError.missingDescription
        }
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
        originalFinancials = try? transaction.readFinancials()
        financialReviewMessage = transaction.financialReviewReason
        if transaction.financialState != .approved {
            financialReviewMessage = financialReviewMessage ?? "旧记录尚未完成财务确认，未计入核算。"
        }
        accountSelection = originalSourceAccountID == nil && originalDestinationAccountID == nil
            ? .unspecified : .keepExisting
        if let originalFinancials {
            amountText = Self.amountInput(originalFinancials.actualAmountCents)
            preservesIndependentMovements = !Self.isOrdinary(originalFinancials, type: type, legacyAmount: transaction.amountCents)
            if preservesIndependentMovements || !originalFinancials.movements.isEmpty {
                accountSelection = .keepExisting
            } else if originalFinancials.paymentMethod == .rmb {
                accountSelection = .rmb
            }
        }
    }
}

enum ManualTransactionError: LocalizedError {
    case invalidAmount
    case amountOutOfRange
    case missingDescription
    case invalidCategory
    case persistenceFailed
    case accountNotFound
    case invalidPaymentMethod
    case independentMovementsRequireReview

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的 SGD 金额，最多保留两位小数。"
        case .amountOutOfRange: "金额超出可保存范围，请输入较小的金额。"
        case .missingDescription: "请填写交易描述。"
        case .invalidCategory: "请选择与个人支出或个人收入对应的分类。"
        case .persistenceFailed: "保存失败，输入内容已保留，请重试。"
        case .accountNotFound: "所选账户已不存在，请重新选择账户或改为未指定。"
        case .invalidPaymentMethod: "人民币支付用于个人消费；记录收入时请选择 SGD 账户或未指定账户。"
        case .independentMovementsRequireReview: "这条记录有独立账户变化，目前可修改日期、分类和说明；金额与支付方式暂不支持在此修改。"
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
            if let financialError = error as? FinancialError { throw financialError }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
