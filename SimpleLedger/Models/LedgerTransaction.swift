import Foundation
import SwiftData

/// Local transaction data only. Creation, validation and financial calculations
/// are handled by the corresponding future workflows, not by SwiftUI views.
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

    /// Exact SGD cents. Expense, income, payment and transfer amounts represent
    /// positive magnitudes; balance adjustments represent signed deltas.
    /// Future input validation must enforce that contract before saving.
    /// No currency conversion or arithmetic is performed by this storage model.
    var amountCents: Int64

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
    /// Future totals must exclude needsReview/rejected entries. A missing
    /// optional account alone does not require review.
    var reviewStatus: ReviewStatus
    var settlementStatus: SettlementStatus?
    private(set) var createdAt: Date
    /// Future write workflows must update this together with their edits.
    var modifiedAt: Date

    static var transactionCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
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
