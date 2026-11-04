import Foundation
import SwiftData
@testable import SimpleLedger

/// Frozen persisted models from Stage 21 commit 4a2e087. Never replace these
/// with current models: this fixture must create an actual pre-candidate store.
enum Stage21StoredModels {
    @Model
    final class RawEntry {
        @Attribute(.unique) private(set) var id: UUID
        private(set) var originalText: String

        /// Full creation instant, never normalized to a day or changed by processing.
        /// Future relative-date parsing must interpret it in Asia/Singapore.
        private(set) var createdAt: Date

        var status: RawEntryStatus
        /// Historical value IDs, not cascading relationships or a list of live rows.
        /// Never remove an ID just because its transaction was deleted: that must
        /// not make the original eligible for publishing the same transaction again.
        var linkedTransactionIDs: [UUID]
        var errorMessage: String?
        /// Future write workflows must update this together with processing metadata.
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            originalText: String,
            createdAt: Date = .now,
            status: RawEntryStatus = .notTranscribed,
            linkedTransactionIDs: [UUID] = [],
            errorMessage: String? = nil,
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.originalText = originalText
            self.createdAt = createdAt
            self.status = status
            self.linkedTransactionIDs = linkedTransactionIDs
            self.errorMessage = errorMessage
            self.updatedAt = updatedAt ?? createdAt
        }
    }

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

        var paymentMethod: PaymentMethod? { paymentMethodRawValue.flatMap(PaymentMethod.init(rawValue:)) }
        var financialState: FinancialState? { financialStateRawValue.flatMap(FinancialState.init(rawValue:)) }

        func readFinancials() throws -> TransactionFinancials {
            guard financialVersion == 1, let actualAmountCents,
                  paymentMethodRawValue == nil || paymentMethod != nil else {
                throw FinancialError.incompleteRecord
            }
            var movements: [AccountMovement] = []
            for (id, delta) in [(movement1AccountID, movement1DeltaCents), (movement2AccountID, movement2DeltaCents)] {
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
                                               movements: movements, paymentMethod: paymentMethod)
            try FinancialEngine.validateStructure(values)
            return values
        }

        /// Call within an isolated, explicitly saved write. Approval must be supplied
        /// by the manual-save or conservative legacy-migration boundary, never inferred
        /// from a successful AI status or a RawEntry relationship.
        func setFinancials(_ values: TransactionFinancials, state: FinancialState) throws {
            try FinancialEngine.validateStructure(values)
            actualAmountCents = values.actualAmountCents
            movement1AccountID = values.movements.first?.accountID
            movement1DeltaCents = values.movements.first?.deltaCents
            movement2AccountID = values.movements.count == 2 ? values.movements[1].accountID : nil
            movement2DeltaCents = values.movements.count == 2 ? values.movements[1].deltaCents : nil
            paymentMethodRawValue = values.paymentMethod?.rawValue
            financialStateRawValue = state.rawValue
            financialVersion = 1
            financialReviewReason = state == .needsReview ? "这笔记录尚需复核，未计入核算。" : nil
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

    @Model
    final class SGDAccount {
        /// Future movements reference this ID, never a mutable name or alias.
        @Attribute(.unique) private(set) var id: UUID
        var name: String
        var type: SGDAccountType
        /// No aliases is represented by an empty collection. Names and aliases are
        /// not unique: matching ambiguous user text belongs to the later workflow.
        var aliases: [String]

        /// Exact signed SGD cents, including zero or an opening overdraft. This is
        /// only the opening amount, not a cached balance or personal income.
        /// FinancialEngine adds validated formal transaction movements using checked
        /// integer arithmetic; it never accumulates into this field.
        var initialBalanceCents: Int64

        /// Fixed by the model; callers cannot configure an RMB account or balance.
        var currencyCode: String { "SGD" }

        init(
            id: UUID = UUID(),
            name: String,
            type: SGDAccountType,
            aliases: [String] = [],
            initialBalanceCents: Int64 = 0
        ) {
            self.id = id
            self.name = name
            self.type = type
            self.aliases = aliases
            self.initialBalanceCents = initialBalanceCents
        }
    }

    @Model
    final class Item {
        var timestamp: Date

        init(timestamp: Date) {
            self.timestamp = timestamp
        }
    }
}
