import Foundation
import SwiftData

enum RawEntryManualPostingError: LocalizedError {
    case sourceChanged

    var errorDescription: String? {
        switch self {
        case .sourceChanged: String(localized: "这条记录已经被转录、处理或删除，没有保存。请返回重新查看。")
        }
    }
}

/// 3.0（2026-11-29）：未转录原文「按原文自己填」。用户在记账页填好的那一笔，
/// 和 AI 确认入账一样留下完成收据（一组、一笔、已入账），原文因此移到「已入账」，
/// 不再出现在未转录里，也不会被「全部转录」处理。不调用 AI。
/// 只在调用方那次写入里改动，和交易一起保存、一起回滚。
enum RawEntryManualPosting {
    static func attach(_ transaction: LedgerTransaction, source: RawEntrySourceSnapshot,
                       in context: ModelContext, now: Date = .now) throws {
        let sourceID = source.id
        var entryQuery = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == sourceID })
        entryQuery.includePendingChanges = false
        let entries = try context.fetch(entryQuery)
        guard entries.count == 1, let entry = entries.first, RawEntrySourceSnapshot(entry) == source,
              entry.status == .notTranscribed || entry.status == .failed,
              entry.transcriptionAttemptID == nil, entry.linkedTransactionIDs.isEmpty else {
            throw RawEntryManualPostingError.sourceChanged
        }
        var groupQuery = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        groupQuery.includePendingChanges = false
        var candidateQuery = FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        candidateQuery.includePendingChanges = false
        var linkedQuery = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        linkedQuery.includePendingChanges = false
        guard try context.fetchCount(groupQuery) == 0, try context.fetchCount(candidateQuery) == 0,
              try context.fetchCount(linkedQuery) == 0 else {
            throw RawEntryManualPostingError.sourceChanged
        }

        // The stored memo (with its location) is what the receipt keeps.
        let source = RawEntrySourceSnapshot(entry)
        transaction.preserveRawEntrySource(source)
        let financials = try transaction.readFinancials()
        // The receipt keeps what was posted, the way 已入账 shows AI postings.
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: transaction.transactionDate, type: transaction.type,
            category: transaction.category, transactionDescription: transaction.transactionDescription,
            actualAmountCents: financials.actualAmountCents, amountBasis: .sgd,
            paymentMethod: financials.paymentMethod,
            movements: financials.movements.map { ParsedAccountMovement(accountID: $0.accountID, deltaCents: $0.deltaCents) },
            merchantOrLocation: transaction.merchantOrLocation, notes: transaction.notes,
            sourceExcerpt: source.originalText, ambiguities: [], currency: transaction.currencyCode)
        let group = PendingCandidateGroup(
            parsed: ParsedCandidateGroup(id: UUID(), source: source, candidates: [candidate], ambiguities: []),
            createdAt: now)
        let row = PendingTransactionCandidate(parsed: candidate, groupID: group.id,
                                              sourceRawEntryID: source.id, position: 0)
        group.approvalID = UUID()
        group.approvedAt = now
        group.approvedCandidateIDs = group.candidateIDs
        group.postedTransactionIDs = [transaction.id]
        group.stateRaw = CandidateGroupState.approved
        group.validationStatusRaw = CandidateValidationState.awaitingConfirmation
        guard group.hasValidCompletionReceipt else { throw RawEntryManualPostingError.sourceChanged }
        context.insert(group)
        context.insert(row)

        entry.linkedTransactionIDs = [transaction.id]
        entry.status = .succeeded
        entry.errorMessage = nil
        entry.updatedAt = now
    }
}
