import Foundation
import SwiftData

struct WorkflowRecoveryReport {
    var recoveredSourceIDs: [UUID] = []
    var failedSourceIDs: [UUID] = []
    var orphanSourceIDs: [UUID] = []
}

/// Repairs only processing metadata from committed local evidence. Each original
/// has its own save boundary: a failure cannot undo another original's recovery
/// or an approval. This routine never sends a request or publishes a transaction.
@MainActor
enum WorkflowRecovery {
    static let interruptedMessage = AppText.stored("上次转录已中断，原文已保留。请主动选择记录后重新转录。")
    static let reviewMessage = AppText.stored("来源或候选记录不完整，原数据已保留。为避免重复入账，暂不能重新转录或批准。")

    static func recover(
        in container: ModelContainer,
        activeAttemptIDs: Set<UUID> = [],
        sourceIDs selectedSourceIDs: Set<UUID>? = nil,
        now: Date = .now,
        persist: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> WorkflowRecoveryReport {
        let inventory = context(container)
        let entries = try inventory.fetch(FetchDescriptor<RawEntry>())
        let sourceIDs = Set(entries.map(\.id))
        let groupSources = try inventory.fetch(FetchDescriptor<PendingCandidateGroup>()).map(\.sourceRawEntryID)
        let candidateSources = try inventory.fetch(FetchDescriptor<PendingTransactionCandidate>()).map(\.sourceRawEntryID)
        var report = WorkflowRecoveryReport()
        report.orphanSourceIDs = Set(groupSources + candidateSources).subtracting(sourceIDs)
            .filter { selectedSourceIDs?.contains($0) ?? true }
            .sorted { $0.uuidString < $1.uuidString }

        let selected = selectedSourceIDs.map { sourceIDs.intersection($0) } ?? sourceIDs
        for sourceID in selected.sorted(by: { $0.uuidString < $1.uuidString }) {
            let writer = context(container)
            var intendedState: State?
            do {
                let originals = try writer.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == sourceID }))
                guard originals.count == 1, let original = originals.first else { continue }
                if let token = original.transcriptionAttemptID, activeAttemptIDs.contains(token) { continue }
                let groups = try writer.fetch(FetchDescriptor<PendingCandidateGroup>(
                    predicate: #Predicate { $0.sourceRawEntryID == sourceID }))
                let candidateRows = try writer.fetch(FetchDescriptor<PendingTransactionCandidate>(
                    predicate: #Predicate { $0.sourceRawEntryID == sourceID }))
                let formalRows = try writer.fetch(FetchDescriptor<LedgerTransaction>(
                    predicate: #Predicate { $0.sourceRawEntryID == sourceID }))
                let state = try recoveredState(original, groups: groups, candidateRows: candidateRows,
                                               hasFormalSource: !formalRows.isEmpty, in: writer)
                guard original.status != state.status || original.errorMessage != state.error
                    || original.linkedTransactionIDs != state.links || original.transcriptionAttemptID != nil else { continue }
                original.status = state.status
                original.errorMessage = state.error
                original.linkedTransactionIDs = state.links
                original.transcriptionAttemptID = nil
                original.updatedAt = now
                intendedState = state
                try persist(writer)
                report.recoveredSourceIDs.append(sourceID)
            } catch {
                writer.rollback()
                // A save may have committed even when its caller lost the
                // acknowledgement. Re-read storage before calling it a failure.
                if let intendedState,
                   let saved = try? context(container).fetch(FetchDescriptor<RawEntry>(
                    predicate: #Predicate { $0.id == sourceID })).first,
                   saved.status == intendedState.status, saved.errorMessage == intendedState.error,
                   saved.linkedTransactionIDs == intendedState.links,
                   saved.transcriptionAttemptID == nil, saved.updatedAt == now {
                    report.recoveredSourceIDs.append(sourceID)
                } else {
                    report.failedSourceIDs.append(sourceID)
                }
            }
        }
        return report
    }

    private struct State {
        let status: RawEntryStatus
        let error: String?
        let links: [UUID]
    }

    private static func recoveredState(
        _ original: RawEntry,
        groups: [PendingCandidateGroup],
        candidateRows: [PendingTransactionCandidate],
        hasFormalSource: Bool,
        in context: ModelContext
    ) throws -> State {
        if groups.count == 1, let group = groups.first,
           group.source == RawEntrySourceSnapshot(original), group.hasValidCompletionReceipt {
            // A receipt remains authoritative after independent transaction or
            // source deletion. Never recreate missing formal rows here.
            var seen = Set<UUID>()
            let links = (original.linkedTransactionIDs + (group.postedTransactionIDs ?? []))
                .filter { seen.insert($0).inserted }
            return State(status: .succeeded, error: nil, links: links)
        }
        if original.status == .succeeded, !groups.isEmpty {
            // Legacy success with a new pending group is ambiguous when its
            // old transaction references are missing. Do not turn that history
            // into permission for sourceForMutation to approve a second time.
            return State(status: .succeeded, error: reviewMessage, links: original.linkedTransactionIDs)
        }
        if groups.count == 1, let group = groups.first,
           group.source == RawEntrySourceSnapshot(original), group.hasNoApprovalReceipt,
           original.linkedTransactionIDs.isEmpty, !hasFormalSource,
           candidateRows.allSatisfy({ $0.groupID == group.id }) {
            let groupID = group.id
            let rows = try context.fetch(FetchDescriptor<PendingTransactionCandidate>(
                predicate: #Predicate { $0.groupID == groupID }))
            if let snapshot = try? PendingCandidateReader.snapshot(group, candidates: rows), !snapshot.isCompleted {
                return State(status: .needsReview, error: nil, links: original.linkedTransactionIDs)
            }
        }
        // Existing legacy status is historical evidence, not a damaged new
        // workflow. Preserve it; readers already keep it out of retry/approval.
        if groups.isEmpty, candidateRows.isEmpty, original.transcriptionAttemptID == nil,
           original.status == .succeeded || original.status == .needsReview {
            return State(status: original.status, error: original.errorMessage, links: original.linkedTransactionIDs)
        }
        if !groups.isEmpty || !candidateRows.isEmpty || hasFormalSource || !original.linkedTransactionIDs.isEmpty
            || original.status == .succeeded || original.status == .needsReview {
            return State(status: .needsReview, error: reviewMessage, links: original.linkedTransactionIDs)
        }
        if original.status == .processing || original.transcriptionAttemptID != nil {
            return State(status: .failed, error: original.errorMessage ?? interruptedMessage,
                         links: original.linkedTransactionIDs)
        }
        return State(status: original.status, error: original.errorMessage, links: original.linkedTransactionIDs)
    }

    private static func context(_ container: ModelContainer) -> ModelContext {
        let result = ModelContext(container)
        result.autosaveEnabled = false
        return result
    }
}
