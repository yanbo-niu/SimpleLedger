import Foundation
import SwiftData

/// Local formal transaction storage. FinancialEngine owns the calculations.
@Model
final class LedgerTransaction {
    @Attribute(.unique) private(set) var id: UUID

    private var storedTransactionDate: Date

    /// A calendar day represented by midnight in Asia/Singapore, independent of
    /// the device time zone. Use the same calendar when displaying this date.
    var transactionDate: Date {
        get { storedTransactionDate }
        set { storedTransactionDate = Self.transactionCalendar.startOfDay(for: newValue) }
    }

    var type: TransactionType
    /// Transfers and balance adjustments need no income/expense category.
    var category: TransactionCategory?
    var transactionDescription: String
    var merchantOrLocation: String?

    /// Legacy SGD cents: expense/income/payment/transfer use positive magnitudes;
    /// adjustments use signed deltas. Retained for historical interpretation and
    /// the ordinary manual form. Financial calculations use the independent
    /// actual amount and movements below, never this field plus a type guess.
    var amountCents: Int64

    // Additive, optional primitive columns retain the exact pre-Stage-15 schema
    // values. nil actual is unknown/unmigrated, never a fabricated zero. The two
    // movement slots avoid relationships, cascades and opaque monetary blobs.
    private(set) var actualAmountCents: Int64?
    private(set) var movement1AccountID: UUID?
    private(set) var movement1DeltaCents: Int64?
    private(set) var movement2AccountID: UUID?
    private(set) var movement2DeltaCents: Int64?
    private(set) var paymentMethodRawValue: String?
    private(set) var financialStateRawValue: String?
    private(set) var financialVersion: Int?
    private(set) var financialReviewReason: String?

    // 3.0 additive optional columns; nil keeps the pre-3.0 meaning.
    /// Currency of the actual amount. nil: SGD.
    private(set) var currencyCodeRaw: String?
    /// Where the user was when recording. nil: Singapore.
    private(set) var locationCodeRaw: String?
    /// 1 or 2: that movement slot is a cross-currency end (a bank card's actual
    /// charge in its primary currency, or one end of an exchange). Its amount
    /// may be nil while it awaits the user's figure (待补充). nil: none.
    private(set) var crossCurrencySlot: Int?
    /// When the cross-currency end's amount was last filled in (最近补充).
    private(set) var crossCurrencyFilledAt: Date?
    /// 3.0 CSV import (stage 6): the import this record came from. Imported
    /// records are history: they count in totals but never move a balance,
    /// also after later edits. nil: recorded in the app.
    private(set) var importBatchID: UUID?

    var currencyCode: String { currencyCodeRaw ?? CurrencyTable.legacyCode }
    /// 3.0 待补充: a cross-currency end still waits for its amount.
    var isAwaitingAmount: Bool {
        guard let slot = crossCurrencySlot else { return false }
        return slot == 1 ? movement1DeltaCents == nil : movement2DeltaCents == nil
    }
    /// A purchase (or income) whose actual charge is still to be filled in.
    var isAwaitingCharge: Bool { isAwaitingAmount && (type == .personalExpense || type == .personalIncome) }
    var locationCode: String { locationCodeRaw ?? LocationTable.legacyCode }

    func setCurrencyCode(_ code: String) { currencyCodeRaw = code }
    func setLocationCode(_ code: String) { locationCodeRaw = code }
    func markImported(batch: UUID) { importBatchID = batch }

    var paymentMethod: PaymentMethod? { paymentMethodRawValue.flatMap(PaymentMethod.init(rawValue:)) }
    var financialState: FinancialState? { financialStateRawValue.flatMap(FinancialState.init(rawValue:)) }

    func readFinancials() throws -> TransactionFinancials {
        guard financialVersion == 1, let actualAmountCents,
              paymentMethodRawValue == nil || paymentMethod != nil else {
            throw FinancialError.incompleteRecord
        }
        var movements: [AccountMovement] = []
        var crossAccountID: UUID?
        guard crossCurrencySlot == nil || crossCurrencySlot == 1 || crossCurrencySlot == 2 else {
            throw FinancialError.incompleteRecord
        }
        for (slot, (id, delta)) in [(1, (movement1AccountID, movement1DeltaCents)),
                                    (2, (movement2AccountID, movement2DeltaCents))] {
            if slot == crossCurrencySlot {
                // 3.0: the cross-currency end; a nil amount is still awaited.
                guard let id else { throw FinancialError.incompleteRecord }
                crossAccountID = id
                if let delta { movements.append(AccountMovement(accountID: id, deltaCents: delta)) }
                continue
            }
            switch (id, delta) {
            case let (.some(id), .some(delta)):
                movements.append(AccountMovement(accountID: id, deltaCents: delta))
            case (.none, .none): break
            default: throw FinancialError.incompleteRecord
            }
        }
        guard movement2AccountID == nil || movement1AccountID != nil else {
            throw FinancialError.incompleteRecord
        }
        let values = TransactionFinancials(actualAmountCents: actualAmountCents,
                                           movements: movements, paymentMethod: paymentMethod,
                                           crossCurrencyAccountID: crossAccountID)
        try FinancialEngine.validateStructure(values)
        return values
    }

    /// Call within an isolated, explicitly saved write. Approval must be supplied
    /// by the manual-save or conservative legacy-migration boundary, never inferred
    /// from a successful AI status or a RawEntry relationship.
    func setFinancials(_ values: TransactionFinancials, state: FinancialState, now: Date = .now) throws {
        try FinancialEngine.validateStructure(values)
        // 3.0: note when the cross-currency end's amount is first filled or
        // changed (最近补充); clear it while the amount is awaited.
        let previous = try? readFinancials()
        let previousCross = previous?.crossCurrencyAccountID.flatMap { id in
            previous?.movements.first { $0.accountID == id }
        }
        var slots: [(UUID, Int64?)] = values.movements.map { ($0.accountID, $0.deltaCents) }
        if values.isAwaitingAmount { slots.append((values.crossCurrencyAccountID!, nil)) }
        actualAmountCents = values.actualAmountCents
        movement1AccountID = slots.first?.0
        movement1DeltaCents = slots.first?.1
        movement2AccountID = slots.count == 2 ? slots[1].0 : nil
        movement2DeltaCents = slots.count == 2 ? slots[1].1 : nil
        if let cross = values.crossCurrencyAccountID, let index = slots.firstIndex(where: { $0.0 == cross }) {
            crossCurrencySlot = index + 1
            let filled = values.movements.first { $0.accountID == cross }
            if filled == nil {
                crossCurrencyFilledAt = nil
            } else if filled != previousCross || crossCurrencyFilledAt == nil {
                crossCurrencyFilledAt = now
            }
        } else {
            crossCurrencySlot = nil
            crossCurrencyFilledAt = nil
        }
        paymentMethodRawValue = values.paymentMethod?.rawValue
        financialStateRawValue = state.rawValue
        financialVersion = 1
        financialReviewReason = state == .needsReview ? AppText.stored("这笔记录尚需复核，未计入核算。") : nil
    }

    func markFinancialReview(_ reason: String) {
        financialVersion = 1
        financialStateRawValue = FinancialState.needsReview.rawValue
        financialReviewReason = reason
    }

    /// Expense/payment: source; income: destination; transfer: both.
    /// Adjustment: destination identifies the adjusted account.
    /// A personal expense with no account still represents personal spending.
    var sourceAccountID: UUID?
    var destinationAccountID: UUID?
    var notes: String?
    private(set) var originalInput: String
    // Optional additive fields keep pre-Stage-12 records valid. These are value
    // snapshots, not SwiftData relationships or evidence of candidate approval.
    private(set) var sourceRawEntryID: UUID?
    private(set) var sourceRawEntryText: String?
    private(set) var sourceRawEntryCreatedAt: Date?

    var rawEntrySource: RawEntrySourceSnapshot? {
        guard let id = sourceRawEntryID, let text = sourceRawEntryText,
              let createdAt = sourceRawEntryCreatedAt else { return nil }
        return RawEntrySourceSnapshot(id: id, originalText: text, createdAt: createdAt)
    }

    /// Called only after the relationship service validates the entire batch.
    func preserveRawEntrySource(_ source: RawEntrySourceSnapshot) {
        sourceRawEntryID = source.id
        sourceRawEntryText = source.originalText
        sourceRawEntryCreatedAt = source.createdAt
    }

    var aiProcessingStatus: AIProcessingStatus
    /// needsReview/rejected entries remain excluded from financial calculations.
    /// An unspecified optional account alone does not require review.
    var reviewStatus: ReviewStatus
    var settlementStatus: SettlementStatus?
    private(set) var createdAt: Date
    /// User edits update this; schema migration preserves the original value.
    var modifiedAt: Date

    static var transactionCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }

    /// 3.10: records dated on or after this day, unsorted.
    static func fetchDescriptor(from day: Date) -> FetchDescriptor<LedgerTransaction> {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.storedTransactionDate >= day })
        descriptor.includePendingChanges = false
        return descriptor
    }

    /// Sort by the stored day, rather than querying the computed date accessor.
    static var ledgerFetchDescriptor: FetchDescriptor<LedgerTransaction> {
        var descriptor = FetchDescriptor<LedgerTransaction>(sortBy: [
            SortDescriptor(\.storedTransactionDate, order: .reverse),
            SortDescriptor(\.createdAt, order: .reverse)
        ])
        descriptor.includePendingChanges = false
        return descriptor
    }

    init(
        id: UUID = UUID(),
        transactionDate: Date,
        type: TransactionType,
        category: TransactionCategory? = nil,
        transactionDescription: String,
        merchantOrLocation: String? = nil,
        amountCents: Int64,
        sourceAccountID: UUID? = nil,
        destinationAccountID: UUID? = nil,
        notes: String? = nil,
        originalInput: String,
        aiProcessingStatus: AIProcessingStatus = .notRequested,
        reviewStatus: ReviewStatus = .notRequired,
        settlementStatus: SettlementStatus? = nil,
        createdAt: Date = .now,
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.storedTransactionDate = Self.transactionCalendar.startOfDay(for: transactionDate)
        self.type = type
        self.category = category
        self.transactionDescription = transactionDescription
        self.merchantOrLocation = merchantOrLocation
        self.amountCents = amountCents
        self.sourceAccountID = sourceAccountID
        self.destinationAccountID = destinationAccountID
        self.notes = notes
        self.originalInput = originalInput
        self.aiProcessingStatus = aiProcessingStatus
        self.reviewStatus = reviewStatus
        self.settlementStatus = settlementStatus
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt ?? createdAt
    }
}
