import Foundation
import SwiftData

enum RawEntryRecallError: LocalizedError, Equatable {
    /// One of its records was changed in the ledger (its name).
    case edited(String)
    /// Some of its records were deleted in the ledger.
    case someDeleted(Int)
    case allDeleted
    case negativeBalance(account: String, amount: String)
    case changed, persistenceFailed

    var errorDescription: String? {
        switch self {
        case .edited(let name): String(localized: "「\(name)」在账本里改过，不能撤回。请到账本里修改或删除。")
        case .someDeleted(let count): String(localized: "这句话记的账有 \(count) 笔已经在账本里删掉，不能撤回。剩下的请到账本里删除。")
        case .allDeleted: String(localized: "这句话记的账都已经在账本里删掉，没有可撤回的。想重新记，就再发一句。")
        case .negativeBalance(let account, let amount):
            String(localized: "撤回后“\(account)”的余额会变成 \(amount)。余额不能为负，所以不能撤回。请先补记收入或转账。")
        case .changed: String(localized: "这句话的状态有变化，什么都没改。请再试一次。")
        case .persistenceFailed: String(localized: "没能保存，什么都没改。请再试一次。")
        }
    }
}

/// Beta 版 长按「撤回」：一句话记的账一起撤掉（还没入账的只去掉候选），原文退回未转录，
/// 编号、记录时间和所在地不变。没有时间限制；账改过、删过或余额会变负时一笔都不动。
/// 带新文字时就是「编辑」：撤回和改字在同一次保存里，要么都成，要么都不成。
@MainActor
enum RawEntryRecall {
    /// Read-only: throws the reason why `recall` would be refused now.
    static func check(_ source: RawEntrySourceSnapshot, in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do { _ = try plan(source, in: context, container: container) } catch { throw safe(error) }
    }

    static func recall(_ source: RawEntrySourceSnapshot, replacingTextWith text: String? = nil,
                       in container: ModelContainer, now: Date = .now, summaries: CandidateSummaryStore? = nil,
                       persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw RawEntrySaveError.emptyInput }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let plan = try plan(source, in: context, container: container)
            let groupID = plan.group.id
            plan.transactions.forEach(context.delete)
            // The payment habits this approval taught are kept in its rows.
            plan.rows.forEach(context.delete)
            context.delete(plan.group)
            plan.entry.linkedTransactionIDs = []
            plan.entry.status = .notTranscribed
            plan.entry.errorMessage = nil
            plan.entry.updatedAt = now
            if let text { plan.entry.replaceText(text, now: now) }
            try persist(context)
            (summaries ?? .shared).remove(groupID)
        } catch {
            context.rollback()
            throw safe(error)
        }
    }

    private struct Plan {
        let entry: RawEntry
        let group: PendingCandidateGroup
        let rows: [PendingTransactionCandidate]
        let transactions: [LedgerTransaction]
    }

    private static func plan(_ source: RawEntrySourceSnapshot, in context: ModelContext,
                             container: ModelContainer) throws -> Plan {
        let id = source.id, optionalID: UUID? = id
        let entries = try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id }))
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(
            predicate: #Predicate { $0.sourceRawEntryID == id }))
        let rows = try context.fetch(FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { $0.sourceRawEntryID == id }))
        let linked = try context.fetch(FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.sourceRawEntryID == optionalID }))
        guard entries.count == 1, let entry = entries.first, RawEntrySourceSnapshot(entry) == source,
              entry.transcriptionAttemptID == nil, groups.count == 1, let group = groups.first,
              group.source == source, rows.allSatisfy({ $0.groupID == group.id }) else {
            throw RawEntryRecallError.changed
        }

        guard group.hasValidCompletionReceipt else {
            guard group.stateRaw == CandidateGroupState.pending, group.hasNoApprovalReceipt, entry.status == .needsReview,
                  linked.isEmpty, entry.linkedTransactionIDs.isEmpty else { throw RawEntryRecallError.changed }
            return Plan(entry: entry, group: group, rows: rows, transactions: [])
        }

        let posted = Set(group.postedTransactionIDs ?? [])
        guard entry.status == .succeeded, Set(entry.linkedTransactionIDs) == posted,
              linked.allSatisfy({ posted.contains($0.id) && $0.rawEntrySource == source }) else {
            throw RawEntryRecallError.changed
        }
        let deleted = posted.count - linked.count
        guard deleted == 0 else {
            throw linked.isEmpty ? RawEntryRecallError.allDeleted : RawEntryRecallError.someDeleted(deleted)
        }
        if let edited = linked.first(where: { $0.modifiedAt != $0.createdAt }) {
            throw RawEntryRecallError.edited(edited.transactionDescription)
        }
        guard linked.allSatisfy({ $0.financialState == .approved }) else { throw RawEntryRecallError.changed }
        do {
            try BalanceGuard.check(container, action: "", removing: posted)
        } catch let error as BalanceGuardError {
            throw RawEntryRecallError.negativeBalance(account: error.accountName,
                                                      amount: Money.display(error.cents, currency: error.currency))
        }
        return Plan(entry: entry, group: group, rows: rows, transactions: linked)
    }

    private static func safe(_ error: Error) -> Error {
        error is RawEntryRecallError ? error : RawEntryRecallError.persistenceFailed
    }
}
