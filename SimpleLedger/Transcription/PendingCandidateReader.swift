import Foundation
import SwiftData

struct PendingCandidateSnapshot: Identifiable {
    let id: UUID
    let source: RawEntrySourceSnapshot
    let candidates: [ParsedTransactionCandidate]
    let ambiguities: [String]
    let formatVersion: Int
    let createdAt: Date
    let updatedAt: Date
    let validationStatus: ParsingValidationStatus
    let revision: Int
    let isCompleted: Bool
    let postedTransactionIDs: [UUID]
    /// 3.15: a reply, whose records are those of this original.
    var linkedOriginalID: UUID?
}

enum PendingCandidateReader {
    static func load(sourceID: UUID, in container: ModelContainer) throws -> PendingCandidateSnapshot? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var groups = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        groups.includePendingChanges = false
        groups.fetchLimit = 1
        guard let group = try context.fetch(groups).first else { return nil }
        let groupID = group.id
        var candidates = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.groupID == groupID })
        candidates.includePendingChanges = false
        return try snapshot(group, candidates: context.fetch(candidates))
    }

    static func loadAll(in container: ModelContainer) throws -> [PendingCandidateSnapshot] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var groupDescriptor = FetchDescriptor<PendingCandidateGroup>()
        groupDescriptor.includePendingChanges = false
        var candidateDescriptor = FetchDescriptor<PendingTransactionCandidate>()
        candidateDescriptor.includePendingChanges = false
        let groups = try context.fetch(groupDescriptor)
        let candidates = try context.fetch(candidateDescriptor)
        return try groups.map { group in
            try snapshot(group, candidates: candidates.filter { $0.groupID == group.id })
        }.sorted {
            if $0.source.createdAt != $1.source.createdAt { return $0.source.createdAt > $1.source.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func snapshot(_ group: PendingCandidateGroup,
                         candidates: [PendingTransactionCandidate]) throws -> PendingCandidateSnapshot {
        let rows = candidates.sorted { $0.position < $1.position }
        let completed = group.hasValidCompletionReceipt
        guard group.formatVersion == 1, (group.revision ?? 0) >= 0,
              completed || (group.stateRaw == CandidateGroupState.pending && group.hasNoApprovalReceipt),
              CandidateValidationState.all.contains(group.validationStatusRaw),
              group.validationStatusRaw == (group.ambiguities.isEmpty && rows.allSatisfy({ $0.ambiguities.isEmpty })
                  ? CandidateValidationState.awaitingConfirmation : CandidateValidationState.needsReview),
              rows.allSatisfy({ $0.validationStatusRaw == ($0.ambiguities.isEmpty ? CandidateValidationState.awaitingConfirmation : CandidateValidationState.needsReview) }),
              Set(group.candidateIDs).count == group.candidateIDs.count,
              rows.map(\.id) == group.candidateIDs,
              rows.map(\.position) == Array(rows.indices),
              rows.allSatisfy({ $0.groupID == group.id && $0.sourceRawEntryID == group.sourceRawEntryID }) else {
            throw TranscriptionError.invalidStoredCandidate
        }
        return PendingCandidateSnapshot(
            id: group.id, source: group.source, candidates: try rows.map { try $0.snapshot() },
            ambiguities: group.ambiguities, formatVersion: group.formatVersion,
            createdAt: group.createdAt, updatedAt: group.updatedAt,
            validationStatus: group.validationStatusRaw == CandidateValidationState.needsReview ? .needsReview : .awaitingConfirmation,
            revision: group.revision ?? 0, isCompleted: completed,
            postedTransactionIDs: group.postedTransactionIDs ?? [], linkedOriginalID: LinkedNotes.original(in: group))
    }
}
