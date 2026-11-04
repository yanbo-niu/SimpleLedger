import Foundation
import SwiftData
@testable import SimpleLedger

/// Frozen six-entity schema from Stage 29 commit 60fa216. The four reused
/// definitions have identical persisted fields at that commit. Do not substitute
/// current models: upgrade tests must first create a real pre-memory store.
enum Stage29PaymentStoredModels {
    typealias Item = Stage21StoredModels.Item
    typealias LedgerTransaction = Stage21StoredModels.LedgerTransaction
    typealias SGDAccount = Stage21StoredModels.SGDAccount
    typealias RawEntry = Stage22StoredModels.RawEntry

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

        // Optional additions preserve Stage 22 stores. A legacy nil revision is 0;
        // absent receipt fields never establish approval from an old status alone.
        var revision: Int?
        var approvalID: UUID?
        var approvedAt: Date?
        var approvedCandidateIDs: [UUID]?
        var postedTransactionIDs: [UUID]?
        var resolvedAmbiguities: [String]?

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

        var hasNoApprovalReceipt: Bool {
            approvalID == nil && approvedAt == nil
                && approvedCandidateIDs == nil && postedTransactionIDs == nil
        }

        /// Completion survives deletion of any published transaction or its source.
        /// Do not consult live ledger rows or current accounts to recognize a receipt.
        var hasValidCompletionReceipt: Bool {
            guard formatVersion == 1, (revision ?? 0) >= 0, approvalID != nil,
                  let approvedAt, approvedAt.timeIntervalSinceReferenceDate.isFinite,
                  let approvedCandidateIDs, let postedTransactionIDs,
                  approvedCandidateIDs == candidateIDs,
                  approvedCandidateIDs.count == postedTransactionIDs.count,
                  Set(approvedCandidateIDs).count == approvedCandidateIDs.count,
                  Set(postedTransactionIDs).count == postedTransactionIDs.count else { return false }
            let calendar = LedgerTransaction.transactionCalendar
            guard calendar.component(.era, from: approvedAt) == 1,
                  (1...9999).contains(calendar.component(.year, from: approvedAt)) else { return false }
            switch stateRaw {
            case "approved": return !approvedCandidateIDs.isEmpty
            case "completedWithoutPosting": return candidateIDs.isEmpty && postedTransactionIDs.isEmpty
            default: return false
            }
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
        /// Retained history of questions explicitly resolved while editing a draft.
        var resolvedAmbiguities: [String]?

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
