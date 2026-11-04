import Foundation
import SwiftData
@testable import SimpleLedger

/// Frozen six-entity Stage 22 schema from f474079. The unchanged four-entity
/// fields use frozen Stage 21 definitions, except RawEntry's added claim token.
/// Never replace these model types with current models in upgrade tests.
enum Stage22StoredModels {
    typealias Item = Stage21StoredModels.Item
    typealias LedgerTransaction = Stage21StoredModels.LedgerTransaction
    typealias SGDAccount = Stage21StoredModels.SGDAccount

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

        /// Optional additive claim token. A stale processing claim is recovered
        /// locally; it is never permission to send this memo automatically.
        var transcriptionAttemptID: UUID?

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
            self.transcriptionAttemptID = nil
        }
    }

    @Model
    final class PendingCandidateGroup {
        @Attribute(.unique) private(set) var id: UUID
        @Attribute(.unique) private(set) var sourceRawEntryID: UUID
        private(set) var originalText: String
        private(set) var sourceCreatedAt: Date
        var formatVersion: Int
        var stateRaw: String
        var validationStatusRaw: String
        var ambiguities: [String]
        var candidateIDs: [UUID]
        private(set) var createdAt: Date
        var updatedAt: Date

        init(parsed: ParsedCandidateGroup, createdAt: Date = .now) {
            id = parsed.id
            sourceRawEntryID = parsed.source.id
            originalText = parsed.source.originalText
            sourceCreatedAt = parsed.source.createdAt
            formatVersion = parsed.formatVersion
            stateRaw = "pending"
            switch parsed.validationStatus {
            case .needsReview: validationStatusRaw = "needsReview"
            case .awaitingConfirmation: validationStatusRaw = "awaitingConfirmation"
            }
            ambiguities = parsed.ambiguities
            candidateIDs = parsed.candidates.map(\.id)
            self.createdAt = createdAt
            updatedAt = createdAt
        }

        var source: RawEntrySourceSnapshot {
            RawEntrySourceSnapshot(id: sourceRawEntryID, originalText: originalText, createdAt: sourceCreatedAt)
        }
    }

    @Model
    final class PendingTransactionCandidate {
        @Attribute(.unique) private(set) var id: UUID
        private(set) var groupID: UUID
        private(set) var sourceRawEntryID: UUID
        var position: Int
        var formatVersion: Int
        var transactionDate: Date?
        var typeRaw: String?
        var categoryRaw: String?
        var transactionDescription: String
        var actualAmountCents: Int64?
        var amountBasisRaw: String
        var paymentMethodRaw: String?
        var movementCount: Int
        var firstAccountID: UUID?
        var firstDeltaCents: Int64?
        var secondAccountID: UUID?
        var secondDeltaCents: Int64?
        var merchantOrLocation: String?
        var notes: String?
        var sourceExcerpt: String
        var ambiguities: [String]
        var validationStatusRaw: String

        init(parsed: ParsedTransactionCandidate, groupID: UUID, sourceRawEntryID: UUID, position: Int) {
            id = parsed.id
            self.groupID = groupID
            self.sourceRawEntryID = sourceRawEntryID
            self.position = position
            formatVersion = 1
            transactionDate = parsed.transactionDate
            typeRaw = parsed.type?.rawValue
            categoryRaw = parsed.category?.rawValue
            transactionDescription = parsed.transactionDescription
            actualAmountCents = parsed.actualAmountCents
            amountBasisRaw = parsed.amountBasis.rawValue
            paymentMethodRaw = parsed.paymentMethod?.rawValue
            movementCount = parsed.movements.count
            firstAccountID = parsed.movements.first?.accountID
            firstDeltaCents = parsed.movements.first?.deltaCents
            secondAccountID = parsed.movements.count > 1 ? parsed.movements[1].accountID : nil
            secondDeltaCents = parsed.movements.count > 1 ? parsed.movements[1].deltaCents : nil
            merchantOrLocation = parsed.merchantOrLocation
            notes = parsed.notes
            sourceExcerpt = parsed.sourceExcerpt
            ambiguities = parsed.ambiguities
            switch parsed.validationStatus {
            case .needsReview: validationStatusRaw = "needsReview"
            case .awaitingConfirmation: validationStatusRaw = "awaitingConfirmation"
            }
        }

        func snapshot() throws -> ParsedTransactionCandidate {
            guard formatVersion == 1, (0...2).contains(movementCount),
                  typeRaw == nil || typeRaw.flatMap(TransactionType.init(rawValue:)) != nil,
                  categoryRaw == nil || categoryRaw.flatMap(TransactionCategory.init(rawValue:)) != nil,
                  paymentMethodRaw == nil || paymentMethodRaw.flatMap(PaymentMethod.init(rawValue:)) != nil,
                  let basis = CandidateAmountBasis(rawValue: amountBasisRaw),
                  ["needsReview", "awaitingConfirmation"].contains(validationStatusRaw),
                  movementCount >= 1 || (firstAccountID == nil && firstDeltaCents == nil),
                  movementCount == 2 || (secondAccountID == nil && secondDeltaCents == nil) else {
                throw TranscriptionError.invalidStoredCandidate
            }
            var movements: [ParsedAccountMovement] = []
            if movementCount > 0 { movements.append(ParsedAccountMovement(accountID: firstAccountID, deltaCents: firstDeltaCents)) }
            if movementCount > 1 { movements.append(ParsedAccountMovement(accountID: secondAccountID, deltaCents: secondDeltaCents)) }
            return ParsedTransactionCandidate(
                id: id, transactionDate: transactionDate, type: typeRaw.flatMap(TransactionType.init(rawValue:)),
                category: categoryRaw.flatMap(TransactionCategory.init(rawValue:)),
                transactionDescription: transactionDescription, actualAmountCents: actualAmountCents,
                amountBasis: basis, paymentMethod: paymentMethodRaw.flatMap(PaymentMethod.init(rawValue:)),
                movements: movements, merchantOrLocation: merchantOrLocation, notes: notes,
                sourceExcerpt: sourceExcerpt, ambiguities: ambiguities)
        }
    }
}
