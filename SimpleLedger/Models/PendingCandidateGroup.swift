import Foundation
import SwiftData

/// A durable draft and, after explicit approval, its retained completion receipt.
/// Value references avoid cascading deletion of either source or candidates.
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
    /// 3.0: the source memo's location, kept with the draft. nil: Singapore.
    var locationCodeRaw: String?

    init(parsed: ParsedCandidateGroup, createdAt: Date = .now) {
        id = parsed.id
        sourceRawEntryID = parsed.source.id
        originalText = parsed.source.originalText
        sourceCreatedAt = parsed.source.createdAt
        formatVersion = parsed.formatVersion
        stateRaw = CandidateGroupState.pending
        switch parsed.validationStatus {
        case .needsReview: validationStatusRaw = CandidateValidationState.needsReview
        case .awaitingConfirmation: validationStatusRaw = CandidateValidationState.awaitingConfirmation
        }
        ambiguities = parsed.ambiguities
        candidateIDs = parsed.candidates.map(\.id)
        locationCodeRaw = parsed.source.location
        self.createdAt = createdAt
        updatedAt = createdAt
    }

    var source: RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: sourceRawEntryID, originalText: originalText, createdAt: sourceCreatedAt,
                               location: locationCodeRaw)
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
        case CandidateGroupState.approved: return !approvedCandidateIDs.isEmpty
        case CandidateGroupState.completedWithoutPosting: return candidateIDs.isEmpty && postedTransactionIDs.isEmpty
        default: return false
        }
    }
}
