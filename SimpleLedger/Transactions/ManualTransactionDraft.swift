import Foundation
import SwiftData

/// An explicit choice is required before replacing any legacy account references.
enum ManualAccountSelection: Codable, Hashable {
    case keepExisting
    case unspecified
    case account(UUID)
    case rmb
    case customAccounts
    /// 3.0: money coming in to a cash, transport or other account that does
    /// not hold the currency yet; the save adds that currency line first.
    case newCurrencyLine(UUID)
    /// 3.0 待补充: a bank card without the record's currency. The line is the
    /// card's primary-currency line; its actual charge may be filled later.
    case cardCharge(UUID)
}

struct ManualTransactionDraft: Codable {
    var date = LedgerClock.today
    var type: TransactionType = .personalExpense
    var category: TransactionCategory = .meal
    var amountText = ""
    /// 3.0: currency of the amount; new entries default to the location's.
    var currency = LocationSettings().defaultCurrency
    /// 3.0: location stored with a new record (nil: the current setting).
    var location: String?
    /// 3.0 实际扣款 for `.cardCharge`, in the card's primary currency; empty
    /// while awaited (待补充). Always typed as a positive amount.
    var actualChargeText = ""
    /// The card's primary currency, for parsing and showing the charge.
    var chargeCurrency: String?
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
    /// 3.15: priced in a currency no account holds (`OutsideCurrencyTable`).
    var hasOutsideCurrency: Bool { OutsideCurrencyTable.contains(currency) }

    /// Payment changes are explicit: a previous independent change must not
    /// silently return when switching away from RMB or an unspecified account.
    mutating func selectPayment(_ selection: ManualAccountSelection) {
        if selection == .customAccounts {
            setCustomMovements(true)
            return
        }
        // A charge belongs to one card in its currency; another choice clears it.
        if selection != accountSelection { actualChargeText = "" }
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
            let cents = try? Money.parse(amountText, currency: currency)
            return originalFinancials.movements.map { movement in
                ManualMovementDraft(accountID: movement.accountID, amountText: cents.map {
                    Money.formatted(previousType == .personalExpense ? -$0 : $0, currency: currency)
                } ?? "")
            }
        }
        if case let .account(id) = accountSelection {
            let cents = try? Money.parse(amountText, currency: currency)
            return [ManualMovementDraft(accountID: id, amountText: cents.map {
                Money.formatted(previousType == .personalExpense ? -$0 : $0, currency: currency)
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
            if let delta = try? Money.parseSigned(movementDrafts[0].amountText), delta != Int64.min {
                oppositeText = Money.formatted(-delta)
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

    /// `originalInput`: 3.0 approved AI candidates keep the memo text instead
    /// of the form snapshot.
    func makeTransaction(id: UUID, originalInput memo: String? = nil) throws -> LedgerTransaction {
        try validateCategoryAndDescription()
        guard let financials = try resolvedFinancials(baseline: nil) else {
            throw ManualTransactionError.accountNotFound
        }
        // Keep the full, untrimmed manual form as a structured input snapshot.
        let originalInput = try memo ?? String(decoding: JSONEncoder().encode(self), as: UTF8.self)
        let transaction = LedgerTransaction(
            id: id, transactionDate: date, type: type, category: isPersonal ? category : nil,
            transactionDescription: description.trimmingCharacters(in: .whitespacesAndNewlines),
            merchantOrLocation: optionalText(merchantOrLocation), amountCents: try legacyAmount(for: financials),
            notes: optionalText(notes), originalInput: originalInput
        )
        applyLegacyAccounts(to: transaction, financials: financials)
        try transaction.setFinancials(financials, state: .approved)
        transaction.setCurrencyCode(currency)
        transaction.setLocationCode(location ?? LocationSettings().current)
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
            let cents = try Money.parse(amountText)
            applyMetadata(to: transaction)
            transaction.type = type
            transaction.amountCents = cents
            transaction.markFinancialReview(AppText.stored("旧账户或财务含义尚未确认，保留原关联，未计入核算。"))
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
        if transaction.currencyCode != currency { transaction.setCurrencyCode(currency) }
        if !sameFinancialMeaning { applyLegacyAccounts(to: transaction, financials: financials) }
        if canRemainApproved {
            try transaction.setFinancials(financials, state: .approved)
        } else {
            // An ordinary edit is not an AI approval or a review-resolution flow.
            try transaction.setFinancials(financials, state: .needsReview)
            transaction.markFinancialReview(AppText.stored("原记录尚未通过财务复核，本次修改未将其批准入账。"))
        }
    }

    func validateAccountSelection(in context: ModelContext, pendingAccountIDs: Set<UUID> = []) throws {
        guard let values = try resolvedFinancials(baseline: originalFinancials), !values.movements.isEmpty else { return }
        try FinancialEngine.validate(values, accountIDs: Self.accountIDs(in: context).union(pendingAccountIDs))
    }

    /// 3.0: an ordinary record moves only lines of its own currency. An
    /// exchange/transfer moves lines of any currency. `pending` maps lines
    /// added in this write to their currency.
    func validateLineCurrencies(in context: ModelContext, pending: [UUID: String] = [:]) throws {
        guard type != .internalTransfer,
              let values = try resolvedFinancials(baseline: originalFinancials), !values.movements.isEmpty else { return }
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        var currencies = Dictionary(try context.fetch(descriptor).map { ($0.id, $0.currencyCode) },
                                    uniquingKeysWith: { first, _ in first })
        currencies.merge(pending) { _, new in new }
        // 3.0: a card's actual charge is in its primary currency, which by
        // definition differs from the record's currency.
        let cross = values.crossCurrencyAccountID
        guard values.movements.filter({ $0.accountID != cross }).allSatisfy({ currencies[$0.accountID] == currency }),
              cross.map({ currencies[$0] != nil && currencies[$0] != currency }) ?? true else {
            throw ManualTransactionError.currencyMismatch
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
        if case .newCurrencyLine = accountSelection { return try Self.accountIDs(in: context) }
        if case .cardCharge = accountSelection { return try Self.accountIDs(in: context) }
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
        var draft = self
        var ids = accountIDs
        // Preview a line still to be added under its account's (group) ID.
        if case let .newCurrencyLine(groupID) = accountSelection {
            draft.accountSelection = .account(groupID)
            ids.insert(groupID)
        }
        guard let values = try draft.resolvedFinancials(baseline: originalFinancials) else { return nil }
        try FinancialEngine.validate(values, accountIDs: ids)
        return values
    }

    /// Independent movements are consumed only in an explicit custom mode or
    /// when retaining a saved custom record. Choosing another payment method
    /// cannot leak hidden custom rows into the saved result.
    private func resolvedFinancials(baseline: TransactionFinancials?) throws -> TransactionFinancials? {
        let actual: Int64
        if isPersonal {
            let cents = try Money.parse(amountText, currency: currency)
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
        case .newCurrencyLine:
            // The saver replaces this with the added line before resolving.
            throw ManualTransactionError.accountNotFound
        case let .cardCharge(id):
            guard isPersonal else { throw ManualTransactionError.invalidSpecialMovement }
            let text = actualChargeText.trimmingCharacters(in: .whitespacesAndNewlines)
            var movements: [AccountMovement] = []
            if !text.isEmpty {
                guard let charge = try? Money.parse(text, currency: chargeCurrency ?? CurrencyTable.legacyCode) else {
                    throw ManualTransactionError.invalidCharge
                }
                movements = [AccountMovement(accountID: id, deltaCents: type == .personalExpense ? -charge : charge)]
            }
            values = TransactionFinancials(actualAmountCents: actual, movements: movements,
                                           paymentMethod: .sgdAccount, crossCurrencyAccountID: id)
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
        // 3.15: an account must be charged in its own currency.
        if hasOutsideCurrency, !isPersonal || values.crossCurrencyAccountID == nil {
            throw ManualTransactionError.needsChargedAccount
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
        currency = transaction.currencyCode
        location = transaction.locationCode
        amountText = Money.formatted(transaction.amountCents, currency: currency)
        description = transaction.transactionDescription
        merchantOrLocation = transaction.merchantOrLocation ?? ""
        notes = transaction.notes ?? ""
        originalSourceAccountID = transaction.sourceAccountID
        originalDestinationAccountID = transaction.destinationAccountID
        originalFinancials = try? transaction.readFinancials()
        financialReviewMessage = AppText.display(transaction.financialReviewReason)
        if transaction.financialState != .approved {
            financialReviewMessage = financialReviewMessage ?? String(localized: "旧记录尚未完成财务确认，未计入核算。")
        }
        accountSelection = originalSourceAccountID == nil && originalDestinationAccountID == nil
            ? .unspecified : .keepExisting
        if let originalFinancials {
            amountText = Money.unsignedFormatted(originalFinancials.actualAmountCents, currency: currency)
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
            // 3.0: a card spend in a foreign currency reopens with its charge.
            if isPersonal, let cross = originalFinancials.crossCurrencyAccountID {
                accountSelection = .cardCharge(cross)
                preservesIndependentMovements = false
                usesCustomMovements = false
                movementDrafts = []
                actualChargeText = originalFinancials.movements.first { $0.accountID == cross }
                    .map { Money.unsignedFormatted($0.deltaCents) } ?? ""
            }
        }
    }
}
