import Foundation
import SwiftData

/// A durable draft, never a LedgerTransaction or an approval receipt.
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
