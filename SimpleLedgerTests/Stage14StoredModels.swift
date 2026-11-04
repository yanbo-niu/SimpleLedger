import Foundation
import SwiftData
@testable import SimpleLedger

/// Frozen persisted transaction fields from Stage 14 commit 4136311. Do not
/// replace this with the current model: migration tests need a real old store.
/// Stage 12, 13 and 14 share this transaction schema; their entity lists differ.
enum Stage14StoredModels {
    @Model
    final class LedgerTransaction {
        @Attribute(.unique) private(set) var id: UUID
        private var storedTransactionDate: Date
        var type: TransactionType
        var category: TransactionCategory?
        var transactionDescription: String
        var merchantOrLocation: String?
        var amountCents: Int64
        var sourceAccountID: UUID?
        var destinationAccountID: UUID?
        var notes: String?
        private(set) var originalInput: String
        private(set) var sourceRawEntryID: UUID?
        private(set) var sourceRawEntryText: String?
        private(set) var sourceRawEntryCreatedAt: Date?
        var aiProcessingStatus: AIProcessingStatus
        var reviewStatus: ReviewStatus
        var settlementStatus: SettlementStatus?
        private(set) var createdAt: Date
        var modifiedAt: Date

        init(
            id: UUID = UUID(), transactionDate: Date, type: TransactionType,
            category: TransactionCategory? = nil, transactionDescription: String,
            merchantOrLocation: String? = nil, amountCents: Int64,
            sourceAccountID: UUID? = nil, destinationAccountID: UUID? = nil,
            notes: String? = nil, originalInput: String,
            aiProcessingStatus: AIProcessingStatus = .notRequested,
            reviewStatus: ReviewStatus = .notRequired, settlementStatus: SettlementStatus? = nil,
            createdAt: Date = .now, modifiedAt: Date? = nil,
            source: RawEntrySourceSnapshot? = nil
        ) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
            self.id = id
            self.storedTransactionDate = calendar.startOfDay(for: transactionDate)
            self.type = type
            self.category = category
            self.transactionDescription = transactionDescription
            self.merchantOrLocation = merchantOrLocation
            self.amountCents = amountCents
            self.sourceAccountID = sourceAccountID
            self.destinationAccountID = destinationAccountID
            self.notes = notes
            self.originalInput = originalInput
            self.sourceRawEntryID = source?.id
            self.sourceRawEntryText = source?.originalText
            self.sourceRawEntryCreatedAt = source?.createdAt
            self.aiProcessingStatus = aiProcessingStatus
            self.reviewStatus = reviewStatus
            self.settlementStatus = settlementStatus
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt ?? createdAt
        }
    }
}
