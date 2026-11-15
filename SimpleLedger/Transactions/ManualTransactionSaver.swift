import Foundation
import Observation
import SwiftData

/// An explicit choice is required before replacing any legacy account references.
enum ManualAccountSelection: Codable, Hashable {
    case keepExisting
    case unspecified
    case account(UUID)
    case rmb
    case customAccounts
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
    var usesCustomMovements = false
    var movementDrafts: [ManualMovementDraft] = []
    private(set) var originalSourceAccountID: UUID?
    private(set) var originalDestinationAccountID: UUID?
    private(set) var originalFinancials: TransactionFinancials?
    private(set) var financialReviewMessage: String?
    private(set) var preservesIndependentMovements = false

    var isPersonal: Bool { type == .personalExpense || type == .personalIncome }

    /// Payment changes are explicit: a previous independent change must not
    /// silently return when switching away from RMB or an unspecified account.
    mutating func selectPayment(_ selection: ManualAccountSelection) {
        if selection == .customAccounts {
            setCustomMovements(true)
            return
        }
        accountSelection = selection
        usesCustomMovements = false
        movementDrafts = []
        if selection == .keepExisting, preservesIndependentMovements,
           let originalFinancials {
            usesCustomMovements = true
            movementDrafts = originalFinancials.movements.map { ManualMovementDraft($0) }
        }
    }

    mutating func setCustomMovements(_ enabled: Bool) {
        guard enabled != usesCustomMovements || (enabled && accountSelection != .customAccounts) else { return }
        if enabled {
            let rows = seedMovements(for: type)
            usesCustomMovements = true
            accountSelection = .customAccounts
            movementDrafts = rows
            if !isPersonal { prepareSpecialRows() }
        } else {
            guard isPersonal else { return }
            let accountID = movementDrafts.first?.accountID
            usesCustomMovements = false
            movementDrafts = []
            accountSelection = accountID.map(ManualAccountSelection.account) ?? .unspecified
        }
    }

    /// UI-only grouping can show expense/income/funds without adding another
    /// persisted financial subtype. No account is inferred from its name/count.
    mutating func prepareForTypeChange(
        from previousType: TransactionType,
        availableAccountIDs: Set<UUID>
    ) {
        guard previousType != type else { return }
        if isPersonal {
            if previousType == .personalExpense || previousType == .personalIncome {
                moveKnownAccountWhenChangingType(from: previousType, availableAccountIDs: availableAccountIDs)
            } else {
                // A transfer's magnitude is not a personal expense or income.
                amountText = ""
            }
            if let first = categories.first { category = first }
        } else {
            movementDrafts = seedMovements(for: previousType)
            usesCustomMovements = true
            accountSelection = .customAccounts
            prepareSpecialRows()
            amountText = "0.00"
        }
    }

    private func seedMovements(for previousType: TransactionType) -> [ManualMovementDraft] {
        if usesCustomMovements && (accountSelection == .customAccounts || accountSelection == .keepExisting) {
            return movementDrafts
        }
        if accountSelection == .keepExisting, let originalFinancials {
            if Self.hasIndependentMovements(originalFinancials) {
                return originalFinancials.movements.map { ManualMovementDraft($0) }
            }
            // Capture the current ordinary preview, not the amount when this
            // editing session opened. This also respects a just-changed type
            // when the optional payment channel remains unspecified.
            let cents = try? SGDAmount.parse(amountText)
            return originalFinancials.movements.map { movement in
                ManualMovementDraft(accountID: movement.accountID, amountText: cents.map {
                    SGDAmount.formatted(previousType == .personalExpense ? -$0 : $0)
                } ?? "")
            }
        }
        if case let .account(id) = accountSelection {
            let cents = try? SGDAmount.parse(amountText)
            return [ManualMovementDraft(accountID: id, amountText: cents.map {
                SGDAmount.formatted(previousType == .personalExpense ? -$0 : $0)
            } ?? "")]
        }
        return []
    }

    private mutating func prepareSpecialRows() {
        let count = type == .internalTransfer ? 2 : 1
        movementDrafts = Array(movementDrafts.prefix(count))
        if movementDrafts.isEmpty { movementDrafts.append(ManualMovementDraft()) }
        if count == 2 && movementDrafts.count == 1 {
            let oppositeText: String
            if let delta = try? SGDAmount.parseSigned(movementDrafts[0].amountText), delta != Int64.min {
                oppositeText = SGDAmount.formatted(-delta)
            } else {
                oppositeText = ""
            }
            movementDrafts.append(ManualMovementDraft(amountText: oppositeText))
        }
    }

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
        try validateCategoryAndDescription()
        guard let financials = try resolvedFinancials(baseline: nil) else {
            throw ManualTransactionError.accountNotFound
        }
        // Keep the full, untrimmed manual form as a structured input snapshot.
        let originalInput = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        let transaction = LedgerTransaction(
            id: id, transactionDate: date, type: type, category: isPersonal ? category : nil,
            transactionDescription: description.trimmingCharacters(in: .whitespacesAndNewlines),
            merchantOrLocation: optionalText(merchantOrLocation), amountCents: try legacyAmount(for: financials),
            notes: optionalText(notes), originalInput: originalInput
        )
        applyLegacyAccounts(to: transaction, financials: financials)
        try transaction.setFinancials(financials, state: .approved)
        return transaction
    }

    /// Existing unknown special records and inconsistent type/actual combinations
    /// cannot be silently interpreted by a form whose special actual is zero.
    static func canEditFinancials(_ transaction: LedgerTransaction) -> Bool {
        let isLegacyPersonal = transaction.type == .personalExpense || transaction.type == .personalIncome
        let hasNoFinancialValues = transaction.actualAmountCents == nil
            && transaction.movement1AccountID == nil && transaction.movement1DeltaCents == nil
            && transaction.movement2AccountID == nil && transaction.movement2DeltaCents == nil
            && transaction.paymentMethodRawValue == nil
        if transaction.financialVersion == nil {
            return isLegacyPersonal && hasNoFinancialValues && transaction.financialStateRawValue == nil
                && transaction.financialReviewReason == nil
        }
        // Unknown versions/states and malformed new values are not legacy data.
        // A metadata edit must never downgrade them or infer replacement amounts.
        guard transaction.financialVersion == 1, let state = transaction.financialState else { return false }
        if let values = try? transaction.readFinancials() {
            return (try? SpecialFinancialValidation.validate(values, type: transaction.type,
                allowUnassignedNonPersonal: FinancialLedgerReader.isApproved(transaction))) != nil
        }
        // Conservative migration intentionally leaves uncertain old amounts nil.
        // Preserve their existing explicit account-resolution path only.
        return isLegacyPersonal && state == .needsReview && hasNoFinancialValues
    }

    /// Validate before mutating; preserve identity, provenance and processing states.
    func apply(to transaction: LedgerTransaction, accountIDs: Set<UUID> = []) throws {
        guard Self.canEditFinancials(transaction) else {
            throw ManualTransactionError.unresolvedFinancials
        }
        try validateCategoryAndDescription()
        let existing = try? transaction.readFinancials()
        // Resolve BEFORE changing legacy type/amount, otherwise a type switch
        // could silently reinterpret an old unknown or backwards account reference.
        let baseline = existing ?? LegacyFinancialMigration.resolve(transaction, accountIDs: accountIDs)
        guard let financials = try resolvedFinancials(baseline: baseline) else {
            // Preserve the previous ordinary-editor behavior for uncertain old
            // references. This path never creates a guessed actual or movement.
            guard isPersonal else { throw ManualTransactionError.unresolvedFinancials }
            let cents = try SGDAmount.parse(amountText)
            applyMetadata(to: transaction)
            transaction.type = type
            transaction.amountCents = cents
            transaction.markFinancialReview("旧账户或财务含义尚未确认，保留原关联，未计入核算。")
            return
        }
        try FinancialEngine.validate(financials, accountIDs: accountIDs)
        let sameFinancialMeaning = existing == financials && transaction.type == type
        // A metadata edit of a historical independent-amount record must not
        // rewrite its legacy magnitude or reference projection unnecessarily.
        let amount = sameFinancialMeaning ? transaction.amountCents : try legacyAmount(for: financials)
        let canRemainApproved = (transaction.aiProcessingStatus == .notRequested
            || (transaction.financialState == .approved && transaction.aiProcessingStatus == .succeeded))
            && (transaction.reviewStatus == .notRequired || transaction.reviewStatus == .approved)
            && (transaction.financialState != .needsReview
                || (existing == nil && accountSelection != .keepExisting))
        applyMetadata(to: transaction)
        transaction.type = type
        transaction.amountCents = amount
        if !sameFinancialMeaning { applyLegacyAccounts(to: transaction, financials: financials) }
        if canRemainApproved {
            try transaction.setFinancials(financials, state: .approved)
        } else {
            // An ordinary edit is not an AI approval or a review-resolution flow.
            try transaction.setFinancials(financials, state: .needsReview)
            transaction.markFinancialReview("原记录尚未通过财务复核，本次修改未将其批准入账。")
        }
    }

    func validateAccountSelection(in context: ModelContext) throws {
        guard let values = try resolvedFinancials(baseline: originalFinancials), !values.movements.isEmpty else { return }
        try FinancialEngine.validate(values, accountIDs: Self.accountIDs(in: context))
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
        if accountSelection == .customAccounts {
            return movementDrafts.isEmpty ? [] : try Self.accountIDs(in: context)
        }
        let hasCustomReferences = usesCustomMovements && !movementDrafts.isEmpty
        guard accountSelection == .keepExisting
            && (hasMovements || hasConventionalLegacyReference || hasCustomReferences) else { return [] }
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
        guard let values = try resolvedFinancials(baseline: originalFinancials) else { return nil }
        try FinancialEngine.validate(values, accountIDs: accountIDs)
        return values
    }

    /// Independent movements are consumed only in an explicit custom mode or
    /// when retaining a saved custom record. Choosing another payment method
    /// cannot leak hidden custom rows into the saved result.
    private func resolvedFinancials(baseline: TransactionFinancials?) throws -> TransactionFinancials? {
        let actual: Int64
        if isPersonal {
            let cents = try SGDAmount.parse(amountText)
            actual = type == .personalExpense ? -cents : cents
        } else {
            actual = 0
        }
        let values: TransactionFinancials
        switch accountSelection {
        case let .account(id):
            guard isPersonal else { throw ManualTransactionError.invalidSpecialMovement }
            values = TransactionFinancials(actualAmountCents: actual,
                movements: [AccountMovement(accountID: id, deltaCents: actual)], paymentMethod: .sgdAccount)
        case .unspecified:
            values = TransactionFinancials(actualAmountCents: actual, movements: [])
        case .rmb:
            guard type == .personalExpense else { throw ManualTransactionError.invalidPaymentMethod }
            values = TransactionFinancials(actualAmountCents: actual, movements: [], paymentMethod: .rmb)
        case .customAccounts:
            guard usesCustomMovements else { throw ManualTransactionError.invalidSpecialMovement }
            let movements = try movementDrafts.map { try $0.movement() }
            values = TransactionFinancials(actualAmountCents: actual, movements: movements,
                paymentMethod: movements.isEmpty ? nil : .sgdAccount)
        case .keepExisting:
            guard let baseline else { return nil }
            if usesCustomMovements {
                let movements = try movementDrafts.map { try $0.movement() }
                values = TransactionFinancials(actualAmountCents: actual, movements: movements,
                    paymentMethod: movements.isEmpty && baseline.paymentMethod == .sgdAccount
                        ? nil : baseline.paymentMethod)
            } else if Self.hasIndependentMovements(baseline) {
                // keepExisting is safe even for a caller-created draft rather
                // than a LedgerReader snapshot. It never authorizes replacing
                // an existing independent delta with the personal amount.
                values = TransactionFinancials(actualAmountCents: actual,
                    movements: baseline.movements, paymentMethod: baseline.paymentMethod)
            } else {
                guard isPersonal else { throw ManualTransactionError.invalidSpecialMovement }
                let movements = baseline.movements.first.map {
                    [AccountMovement(accountID: $0.accountID, deltaCents: actual)]
                } ?? []
                values = TransactionFinancials(actualAmountCents: actual,
                    movements: movements, paymentMethod: baseline.paymentMethod)
            }
        }
        try SpecialFinancialValidation.validate(values, type: type,
            allowUnassignedNonPersonal: baseline?.actualAmountCents == 0 && baseline?.movements.isEmpty == true)
        return values
    }

    private static func hasIndependentMovements(_ values: TransactionFinancials) -> Bool {
        values.actualAmountCents == 0 || values.movements.count > 1
            || values.movements.contains { $0.deltaCents != values.actualAmountCents }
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
        transaction.category = isPersonal ? category : nil
        transaction.transactionDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        transaction.merchantOrLocation = optionalText(merchantOrLocation)
        transaction.notes = optionalText(notes)
    }

    private func legacyAmount(for values: TransactionFinancials) throws -> Int64 {
        if type == .balanceAdjustment {
            guard let movement = values.movements.first else { throw ManualTransactionError.invalidSpecialMovement }
            return movement.deltaCents
        }
        let signed = isPersonal ? values.actualAmountCents : (values.movements.first?.deltaCents ?? 0)
        guard signed.magnitude <= UInt64(Int64.max) else { throw ManualTransactionError.amountOutOfRange }
        return Int64(signed.magnitude)
    }

    /// Keep the old fields' source/decrease and destination/increase meaning.
    /// The complete zero-to-two movements remain authoritative in new fields.
    private func applyLegacyAccounts(to transaction: LedgerTransaction, financials: TransactionFinancials) {
        if type == .balanceAdjustment {
            transaction.sourceAccountID = nil
            transaction.destinationAccountID = financials.movements.first?.accountID
        } else {
            transaction.sourceAccountID = financials.movements.first { $0.deltaCents < 0 }?.accountID
            transaction.destinationAccountID = financials.movements.first { $0.deltaCents > 0 }?.accountID
        }
    }

    private func validateCategoryAndDescription() throws {
        guard !isPersonal || categories.contains(category) else {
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
            if preservesIndependentMovements {
                usesCustomMovements = true
                movementDrafts = originalFinancials.movements.map { ManualMovementDraft($0) }
            }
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
    case invalidMovementAmount
    case missingMovementAccount
    case invalidSpecialMovement
    case invalidTransfer
    case unresolvedFinancials

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的 SGD 金额，最多保留两位小数。"
        case .amountOutOfRange: "金额超出可保存范围，请输入较小的金额。"
        case .missingDescription: "请填写交易内容。"
        case .invalidCategory: "请选择与个人支出或个人收入对应的分类。"
        case .persistenceFailed: "保存失败，输入内容已保留，请重试。"
        case .accountNotFound: "所选账户已不存在，请重新选择账户或改为未指定。"
        case .invalidPaymentMethod: "人民币支付用于个人消费；记录收入时请选择 SGD 账户或未指定账户。"
        case .invalidMovementAmount: "请输入有效的 SGD 账户变化，最多保留两位小数；负数表示减少，正数表示增加。"
        case .missingMovementAccount: "请为每条账户变化选择一个现有 SGD 账户。"
        case .invalidSpecialMovement: "非个人收付和余额调整需要一个 SGD 账户及非零变动，实际个人收支为 0。"
        case .invalidTransfer: "账户间转账需要两个不同的 SGD 账户，一减一增且金额相等，实际个人收支为 0。"
        case .unresolvedFinancials: "该旧交易的收支性质尚未确定，暂不支持在此修改金额或账户，请保留原交易。"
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
