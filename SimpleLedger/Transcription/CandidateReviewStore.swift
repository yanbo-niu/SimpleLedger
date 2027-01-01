import Foundation
import SwiftData

enum CandidateReviewError: LocalizedError, Equatable {
    case changed, invalidCandidate, unresolved, persistenceFailed, alreadyCompleted, busy, undoUnavailable

    var errorDescription: String? {
        switch self {
        case .changed: String(localized: "候选或来源已变化，请重新打开后核对。尚未入账。")
        case .invalidCandidate: String(localized: "日期、分类、金额方向、支付方式或账户变化不一致，请核对后保存。")
        case .unresolved: String(localized: "仍有缺失信息或未解决的疑问，请逐笔补充并确认后再入账。")
        case .persistenceFailed: String(localized: "未能确认本机保存结果，请重新读取后重试。原文和已保存的处理结果会保留。")
        case .alreadyCompleted: String(localized: "这组记录已完成处理，不能再次修改候选或入账。")
        case .busy: String(localized: "正在保存这组记录，请稍后重新查看。")
        case .undoUnavailable: String(localized: "这次入账已无法撤销（交易已被修改、删除或已超过撤销时间）。如需更正，请到账本中修改或删除。")
        }
    }
}

/// A review confirmation freezes the exact group revision and membership.
/// Creating or discarding this value performs no writes.
struct CandidateApprovalRequest: Identifiable {
    let id = UUID()
    let groupID: UUID
    let revision: Int
    let candidateIDs: [UUID]
    var count: Int { candidateIDs.count }
}

struct CandidateApprovalResult {
    let transactionIDs: [UUID]
    let wasAlreadyCompleted: Bool
}

/// All mutations are synchronous on the main actor, with no suspension between
/// re-reading committed values and the single atomic save. Neither view contexts
/// nor manual transaction saving services participate in this transaction.
@MainActor
final class CandidateReviewStore {
    private let persist: (ModelContext) throws -> Void
    private let paymentMemory: PaymentPreferenceStore
    private let summaries: CandidateSummaryStore
    private static var activeGroups: Set<UUID> = []
    /// How long "撤销" stays available after a confirmation (2.10: 10 s). The
    /// history toast is shown for the same time, so the two always agree.
    nonisolated static let undoWindow: TimeInterval = 10

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() },
         paymentMemory: PaymentPreferenceStore? = nil,
         summaries: CandidateSummaryStore? = nil) {
        self.persist = persist
        self.paymentMemory = paymentMemory ?? PaymentPreferenceStore()
        self.summaries = summaries ?? .shared
    }

    /// The temporary AI explanation exists only while the group is pending.
    func summary(for group: PendingCandidateSnapshot) -> String? {
        group.isCompleted ? nil : summaries.summary(for: group.id)
    }

    func saveCandidate(groupID: UUID, expectedRevision: Int, draft: CandidateEditDraft,
                       in container: ModelContainer) throws {
        try mutate(groupID: groupID, in: container) { context, group in
            let rows = try self.pendingRows(group, revision: expectedRevision, in: context)
            let old = rows.first { $0.id == draft.id }
            if old == nil {
                let id = draft.id
                guard try context.fetchCount(FetchDescriptor<PendingTransactionCandidate>(
                    predicate: #Predicate { $0.id == id })) == 0 else { throw CandidateReviewError.changed }
            }
            let accounts = try self.accounts(in: context)
            // Reasons come from committed storage, never from a caller's stale
            // draft. Clearing them requires an explicit resolution choice.
            var preserved = old?.ambiguities ?? []
            // 3.0: choosing a different currency answers the currency doubt.
            if let old, old.currencyCodeRaw != draft.currency {
                preserved.removeAll { CandidateIssueText.currencyDoubts.contains($0) }
            }
            // 3.2: an account change now entered in the account's own currency
            // answers "this account lacks the currency".
            if draft.hasCrossCurrencyMovement {
                preserved.removeAll { CandidateIssueText.accountCurrencyDoubts.contains($0) }
            }
            let settled = preserved.filter(draft.settledDoubts.contains)
            preserved.removeAll(where: draft.settledDoubts.contains)
            preserved += draft.newDoubts.filter { !preserved.contains($0) }
            let candidate = try CandidateReviewValidation.validate(
                draft.candidate(preserving: preserved), source: group.source,
                accountIDs: Set(accounts.map(\.id)))
            let row = old ?? PendingTransactionCandidate(parsed: candidate, groupID: group.id,
                                                         sourceRawEntryID: group.sourceRawEntryID, position: rows.count)
            if old == nil {
                row.originalPaymentSelection = "manual"
            } else if row.originalPaymentSelection == nil {
                // Old pending rows acquire a baseline only when explicitly
                // edited. Never backfill preferences from historical approvals.
                let original = try row.snapshot()
                row.originalPaymentSelection = PaymentPreferenceStore.selectionSignature(
                    paymentMethod: original.paymentMethod, movements: original.movements)
            }
            if draft.resolvesAmbiguities {
                let resolved = (old?.ambiguities ?? []).filter { !candidate.ambiguities.contains($0) }
                row.resolvedAmbiguities = Self.unique((row.resolvedAmbiguities ?? []) + resolved)
            }
            if !settled.isEmpty { row.resolvedAmbiguities = Self.unique((row.resolvedAmbiguities ?? []) + settled) }
            Self.apply(candidate, to: row)
            if old == nil {
                context.insert(row)
                group.candidateIDs.append(row.id)
            }
            self.updateValidation(group, rows: old == nil ? rows + [row] : rows)
            try self.advance(group)
        }
    }

    func removeCandidate(groupID: UUID, expectedRevision: Int, candidateID: UUID,
                         in container: ModelContainer) throws {
        try mutate(groupID: groupID, in: container) { context, group in
            let rows = try self.pendingRows(group, revision: expectedRevision, in: context)
            guard let removed = rows.first(where: { $0.id == candidateID }) else { throw CandidateReviewError.changed }
            let remaining = rows.filter { $0.id != candidateID }
            for (position, row) in remaining.enumerated() { row.position = position }
            group.candidateIDs = remaining.map(\.id)
            context.delete(removed)
            self.updateValidation(group, rows: remaining)
            try self.advance(group)
        }
    }

    /// 不记这笔 in the chat's card (3.12). True when nothing of the original is
    /// left: its results are taken away and it is 未转录 again, in one save.
    /// While other records remain, the original keeps its one group, so it can
    /// neither be transcribed nor posted a second time.
    func skipCandidate(groupID: UUID, expectedRevision: Int, candidateID: UUID,
                       in container: ModelContainer) throws -> Bool {
        var isUntranscribed = false
        try mutate(groupID: groupID, in: container) { context, group in
            let rows = try self.pendingRows(group, revision: expectedRevision, in: context)
            guard let skipped = rows.first(where: { $0.id == candidateID }) else { throw CandidateReviewError.changed }
            let remaining = rows.filter { $0.id != candidateID }
            context.delete(skipped)
            guard remaining.isEmpty else {
                for (position, row) in remaining.enumerated() { row.position = position }
                group.candidateIDs = remaining.map(\.id)
                self.updateValidation(group, rows: remaining)
                return try self.advance(group)
            }
            let source = try self.sourceForMutation(group, in: context)
            context.delete(group)
            source.status = .notTranscribed
            source.errorMessage = nil
            source.updatedAt = .now
            for reply in try LinkedNotes.followers(of: source.id, in: context) {
                context.delete(reply.group)
                reply.note.status = .notTranscribed
                reply.note.updatedAt = .now
            }
            isUntranscribed = true
        }
        if isUntranscribed { summaries.remove(groupID) }
        return isUntranscribed
    }

    func resolveGroupAmbiguities(groupID: UUID, expectedRevision: Int, in container: ModelContainer) throws {
        try mutate(groupID: groupID, in: container) { context, group in
            let rows = try self.pendingRows(group, revision: expectedRevision, in: context)
            group.resolvedAmbiguities = Self.unique((group.resolvedAmbiguities ?? []) + group.ambiguities)
            group.ambiguities = []
            self.updateValidation(group, rows: rows)
            try self.advance(group)
        }
    }

    func prepareApproval(groupID: UUID, expectedRevision: Int, in container: ModelContainer) throws -> CandidateApprovalRequest {
        let context = Self.context(container)
        let group = try find(groupID, in: context)
        let rows = try pendingRows(group, revision: expectedRevision, in: context)
        _ = try validatedCandidates(group, rows: rows, in: context)
        return CandidateApprovalRequest(groupID: group.id, revision: expectedRevision, candidateIDs: group.candidateIDs)
    }

    func approve(_ request: CandidateApprovalRequest, in container: ModelContainer) throws -> CandidateApprovalResult {
        guard Self.activeGroups.insert(request.groupID).inserted else { throw CandidateReviewError.busy }
        defer { Self.activeGroups.remove(request.groupID) }
        let context = Self.context(container)
        do {
            let group = try find(request.groupID, in: context)
            // Durable receipts win before source/account/ledger lookups. Deleting
            // a posted transaction or the original can never republish a group.
            if group.hasValidCompletionReceipt {
                summaries.remove(group.id)
                return CandidateApprovalResult(transactionIDs: group.postedTransactionIDs!, wasAlreadyCompleted: true)
            }
            let rows = try pendingRows(group, revision: request.revision, in: context)
            guard request.candidateIDs == group.candidateIDs else { throw CandidateReviewError.changed }
            let source = try sourceForMutation(group, in: context)
            let candidates = try validatedCandidates(group, rows: rows, in: context)
            // 3.0: a candidate with a currency is posted by the manual-entry
            // rules (its line, a bank card's 待补充, a new incoming line);
            // a pre-3.0 candidate keeps its SGD path.
            let builder = CandidateTransactionBuilder(groups: try AccountStore.groups(in: container),
                                                      source: group.source)
            let lineCurrencies = try AccountStore.currencies(in: container)
            var transactions: [LedgerTransaction] = []
            for candidate in candidates {
                if candidate.currency != nil {
                    transactions.append(try builder.transaction(for: candidate, in: context))
                } else {
                    // A pre-3.0 candidate's amounts are SGD: SGD rows only.
                    guard candidate.movements.allSatisfy({ movement in
                        movement.accountID.map { lineCurrencies[$0] == CurrencyTable.legacyCode } ?? true
                    }) else { throw ManualTransactionError.currencyMismatch }
                    let values = try CandidateReviewValidation.financials(candidate)
                    transactions.append(try makeTransaction(candidate, values: values, source: group.source))
                }
            }
            let added = try transactions.map { try FinancialLedgerReader.record($0) }

            // Check the whole resulting financial state before inserting any
            // record, so overflows cannot leave a newly unusable balance/total.
            if !transactions.isEmpty {
                let stored = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
                let records = try stored.map { try FinancialLedgerReader.record($0) } + added
                _ = try FinancialEngine.calculate(
                    accounts: FinancialLedgerReader.accounts(in: context)
                        + builder.newLines.keys.map { FinancialAccount(id: $0, initialBalanceCents: 0) },
                    transactions: records)
                try BalanceGuard.check(container, action: String(localized: "确认入账"), adding: added,
                                       openings: builder.newLines.mapValues { _ in 0 }, newLines: builder.newLines)
            }

            for transaction in transactions { context.insert(transaction) }
            let now = Date.now
            let ids = transactions.map(\.id)
            group.approvalID = request.id
            group.approvedAt = now
            group.approvedCandidateIDs = group.candidateIDs
            group.postedTransactionIDs = ids
            group.stateRaw = ids.isEmpty ? CandidateGroupState.completedWithoutPosting : CandidateGroupState.approved
            group.validationStatusRaw = CandidateValidationState.awaitingConfirmation
            group.updatedAt = now
            source.linkedTransactionIDs = ids
            source.status = .succeeded
            source.errorMessage = nil
            source.transcriptionAttemptID = nil
            source.updatedAt = now
            // 3.15: its replies are part of these records and need none of their own.
            for reply in try LinkedNotes.followers(of: source.id, in: context) {
                LinkedNotes.complete(reply.group, reply.note, approvalID: request.id, now: now)
            }
            guard group.hasValidCompletionReceipt else { throw CandidateReviewError.changed }
            // Evidence and posting share one commit and rollback boundary. A
            // replay returns above, so clearing memory cannot relearn old groups.
            try paymentMemory.stageApproval(rows: rows, candidates: candidates, group: group,
                                            accounts: accounts(in: context), in: context)
            try persist(context)
            summaries.remove(group.id)
            return CandidateApprovalResult(transactionIDs: ids, wasAlreadyCompleted: false)
        } catch {
            context.rollback()
            // A save may have committed even when its caller did not receive a
            // successful acknowledgement. Verify durable state after rollback;
            // never report a valid posting as failed or attempt to publish it
            // again. An unreadable/partial receipt remains conservatively blocked.
            let verification = Self.context(container)
            if let completed = try? find(request.groupID, in: verification),
               completed.hasValidCompletionReceipt {
                summaries.remove(request.groupID)
                return CandidateApprovalResult(transactionIDs: completed.postedTransactionIDs!,
                                               wasAlreadyCompleted: true)
            }
            throw Self.safe(error)
        }
    }

    /// "撤销" right after a confirmation (2.3). Removes exactly the transactions
    /// this receipt posted, only while all of them are still unchanged, together
    /// with the receipt and the payment habits this approval taught, in one save.
    /// The group returns to pending at a new revision, so the old confirmation
    /// can never replay; a later confirmation is a fresh, normal approval.
    /// Any mismatch writes nothing and throws `undoUnavailable`.
    func undoApproval(groupID: UUID, approvalID: UUID, restoringSummary summary: String? = nil, now: Date = .now,
                      window: TimeInterval = CandidateReviewStore.undoWindow, in container: ModelContainer) throws {
        guard Self.activeGroups.insert(groupID).inserted else { throw CandidateReviewError.busy }
        defer { Self.activeGroups.remove(groupID) }
        let context = Self.context(container)
        do {
            let group = try find(groupID, in: context)
            guard group.hasValidCompletionReceipt, group.stateRaw == CandidateGroupState.approved, group.approvalID == approvalID,
                  let approvedAt = group.approvedAt, now.timeIntervalSince(approvedAt) <= window,
                  now.timeIntervalSince(approvedAt) >= -60,
                  let posted = group.postedTransactionIDs, !posted.isEmpty else {
                throw CandidateReviewError.undoUnavailable
            }
            var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { posted.contains($0.id) })
            descriptor.includePendingChanges = false
            let transactions = try context.fetch(descriptor)
            guard transactions.count == posted.count, transactions.allSatisfy({
                $0.rawEntrySource == group.source && $0.modifiedAt == $0.createdAt && $0.financialState == .approved
            }) else { throw CandidateReviewError.undoUnavailable }

            let sourceID = group.sourceRawEntryID
            var sources = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == sourceID })
            sources.includePendingChanges = false
            let entries = try context.fetch(sources)
            guard entries.count == 1, let source = entries.first, RawEntrySourceSnapshot(source) == group.source,
                  source.status == .succeeded, Set(source.linkedTransactionIDs) == Set(posted) else {
                throw CandidateReviewError.undoUnavailable
            }
            let id = group.id
            var candidates = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.groupID == id })
            candidates.includePendingChanges = false
            let rows = try context.fetch(candidates).sorted { $0.position < $1.position }
            guard rows.map(\.id) == group.candidateIDs else { throw CandidateReviewError.undoUnavailable }

            try BalanceGuard.check(container, action: String(localized: "撤销这次入账"), removing: Set(posted))
            for transaction in transactions { context.delete(transaction) }
            for row in rows { row.paymentPreferenceData = nil }
            group.approvalID = nil
            group.approvedAt = nil
            group.approvedCandidateIDs = nil
            group.postedTransactionIDs = nil
            group.stateRaw = CandidateGroupState.pending
            updateValidation(group, rows: rows)
            try advance(group)
            source.linkedTransactionIDs = []
            source.status = .needsReview
            source.updatedAt = now
            for reply in try LinkedNotes.followers(of: source.id, approvalID: approvalID, in: context) {
                reply.group.approvalID = nil
                reply.group.approvedAt = nil
                reply.group.approvedCandidateIDs = nil
                reply.group.postedTransactionIDs = nil
                reply.group.stateRaw = CandidateGroupState.pending
                try advance(reply.group)
                reply.note.status = .needsReview
                reply.note.updatedAt = now
            }
            try persist(context)
            if let summary { summaries.save(summary, for: groupID) }
        } catch {
            context.rollback()
            throw Self.safe(error)
        }
    }

    /// "删除" in 待批准 (2.3): the user states this original needs no posting.
    /// Same end state as removing every candidate and confirming the empty
    /// group: a durable "已处理，无需入账" receipt, no transaction created.
    func completeWithoutPosting(groupID: UUID, expectedRevision: Int, in container: ModelContainer) throws {
        try mutate(groupID: groupID, in: container) { context, group in
            let rows = try self.pendingRows(group, revision: expectedRevision, in: context)
            let source = try self.sourceForMutation(group, in: context)
            for row in rows { context.delete(row) }
            let now = Date.now
            group.candidateIDs = []
            group.resolvedAmbiguities = Self.unique((group.resolvedAmbiguities ?? []) + group.ambiguities)
            group.ambiguities = []
            try self.advance(group)
            group.approvalID = UUID()
            group.approvedAt = now
            group.approvedCandidateIDs = []
            group.postedTransactionIDs = []
            group.stateRaw = CandidateGroupState.completedWithoutPosting
            group.validationStatusRaw = CandidateValidationState.awaitingConfirmation
            source.linkedTransactionIDs = []
            source.status = .succeeded
            source.errorMessage = nil
            source.transcriptionAttemptID = nil
            source.updatedAt = now
            for reply in try LinkedNotes.followers(of: source.id, in: context) {
                LinkedNotes.complete(reply.group, reply.note, approvalID: group.approvalID ?? UUID(), now: now)
            }
            guard group.hasValidCompletionReceipt else { throw CandidateReviewError.changed }
        }
        summaries.remove(groupID)
    }

    private func mutate(groupID: UUID, in container: ModelContainer,
                        operation: (ModelContext, PendingCandidateGroup) throws -> Void) throws {
        guard Self.activeGroups.insert(groupID).inserted else { throw CandidateReviewError.busy }
        defer { Self.activeGroups.remove(groupID) }
        let context = Self.context(container)
        do {
            let group = try find(groupID, in: context)
            try operation(context, group)
            try persist(context)
        } catch {
            context.rollback()
            throw Self.safe(error)
        }
    }

    private func pendingRows(_ group: PendingCandidateGroup, revision: Int,
                             in context: ModelContext) throws -> [PendingTransactionCandidate] {
        guard !group.hasValidCompletionReceipt else { throw CandidateReviewError.alreadyCompleted }
        guard group.stateRaw == CandidateGroupState.pending, group.hasNoApprovalReceipt,
              (group.revision ?? 0) == revision, revision >= 0 else { throw CandidateReviewError.changed }
        let id = group.id
        var descriptor = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.groupID == id })
        descriptor.includePendingChanges = false
        let rows = try context.fetch(descriptor).sorted { $0.position < $1.position }
        _ = try PendingCandidateReader.snapshot(group, candidates: rows)
        _ = try sourceForMutation(group, in: context)
        return rows
    }

    private func sourceForMutation(_ group: PendingCandidateGroup, in context: ModelContext) throws -> RawEntry {
        let sourceID = group.sourceRawEntryID
        var descriptor = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == sourceID })
        descriptor.includePendingChanges = false
        let entries = try context.fetch(descriptor)
        guard entries.count == 1, let source = entries.first,
              RawEntrySourceSnapshot(source) == group.source, source.status == .needsReview,
              source.transcriptionAttemptID == nil, source.linkedTransactionIDs.isEmpty else {
            throw CandidateReviewError.changed
        }
        var reverse = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        reverse.includePendingChanges = false
        guard try context.fetchCount(reverse) == 0 else { throw CandidateReviewError.changed }
        // A detached row is still saved user work. Do not approve only the
        // visible group and silently complete a source with other pending rows.
        let groupID = group.id
        var detached = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate {
            $0.sourceRawEntryID == sourceID && $0.groupID != groupID
        })
        detached.includePendingChanges = false
        guard try context.fetchCount(detached) == 0 else { throw CandidateReviewError.changed }
        return source
    }

    private func validatedCandidates(_ group: PendingCandidateGroup, rows: [PendingTransactionCandidate],
                                     in context: ModelContext) throws -> [ParsedTransactionCandidate] {
        guard group.ambiguities.isEmpty else { throw CandidateReviewError.unresolved }
        let accountIDs = Set(try accounts(in: context).map(\.id))
        return try rows.map { row in
            let candidate = try CandidateReviewValidation.validate(row.snapshot(), source: group.source, accountIDs: accountIDs)
            // 提示词 1.0: a 3.0 兑换／转账 may leave one amount to fill later;
            // CandidateTransactionBuilder checks it by the exchange rules.
            // 3.2: so may a personal record's cross-currency change.
            if candidate.currency != nil && candidate.type == .internalTransfer || candidate.hasCrossCurrencyMovement {
                guard candidate.ambiguities.isEmpty else { throw CandidateReviewError.unresolved }
            } else {
                _ = try CandidateReviewValidation.financials(candidate)
            }
            return candidate
        }
    }

    private func makeTransaction(_ candidate: ParsedTransactionCandidate, values: TransactionFinancials,
                                 source: RawEntrySourceSnapshot) throws -> LedgerTransaction {
        guard let date = candidate.transactionDate, let type = candidate.type else { throw CandidateReviewError.unresolved }
        let signed = values.actualAmountCents != 0 ? values.actualAmountCents : (values.movements.first?.deltaCents ?? 0)
        let amount: Int64
        if type == .balanceAdjustment { amount = signed }
        else {
            guard signed.magnitude <= UInt64(Int64.max) else { throw FinancialError.overflow }
            amount = Int64(signed.magnitude)
        }
        let transaction = LedgerTransaction(
            transactionDate: date, type: type, category: candidate.category,
            transactionDescription: candidate.transactionDescription, merchantOrLocation: candidate.merchantOrLocation,
            amountCents: amount,
            sourceAccountID: type == .balanceAdjustment ? nil : values.movements.first { $0.deltaCents < 0 }?.accountID,
            destinationAccountID: type == .balanceAdjustment ? values.movements.first?.accountID : values.movements.first { $0.deltaCents > 0 }?.accountID,
            notes: candidate.notes, originalInput: source.originalText,
            aiProcessingStatus: .succeeded, reviewStatus: .approved)
        try transaction.setFinancials(values, state: .approved)
        transaction.preserveRawEntrySource(source)
        return transaction
    }

    private func advance(_ group: PendingCandidateGroup) throws {
        let (next, overflow) = (group.revision ?? 0).addingReportingOverflow(1)
        guard !overflow else { throw CandidateReviewError.changed }
        group.revision = next
        group.updatedAt = .now
    }

    private func updateValidation(_ group: PendingCandidateGroup, rows: [PendingTransactionCandidate]) {
        group.validationStatusRaw = group.ambiguities.isEmpty && rows.allSatisfy { $0.ambiguities.isEmpty }
            ? CandidateValidationState.awaitingConfirmation : CandidateValidationState.needsReview
    }

    private static func apply(_ value: ParsedTransactionCandidate, to row: PendingTransactionCandidate) {
        row.transactionDate = value.transactionDate
        row.typeRaw = value.type?.rawValue
        row.categoryRaw = value.category?.rawValue
        row.transactionDescription = value.transactionDescription
        row.actualAmountCents = value.actualAmountCents
        row.amountBasisRaw = value.amountBasis.rawValue
        row.paymentMethodRaw = value.paymentMethod?.rawValue
        row.movementCount = value.movements.count
        row.firstAccountID = value.movements.first?.accountID
        row.firstDeltaCents = value.movements.first?.deltaCents
        row.secondAccountID = value.movements.count == 2 ? value.movements[1].accountID : nil
        row.secondDeltaCents = value.movements.count == 2 ? value.movements[1].deltaCents : nil
        row.merchantOrLocation = value.merchantOrLocation
        row.notes = value.notes
        row.ambiguities = value.ambiguities
        row.currencyCodeRaw = value.currency
        row.secondCurrencyCodeRaw = value.secondCurrency
        row.validationStatusRaw = value.ambiguities.isEmpty ? CandidateValidationState.awaitingConfirmation : CandidateValidationState.needsReview
    }

    private func find(_ id: UUID, in context: ModelContext) throws -> PendingCandidateGroup {
        var descriptor = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.id == id })
        descriptor.includePendingChanges = false
        guard let group = try context.fetch(descriptor).first else { throw CandidateReviewError.changed }
        return group
    }

    /// Rows a candidate may name: 3.0 candidates name an account by its group
    /// ID, which is its first row's ID; pre-3.0 candidates name SGD rows,
    /// whose group IDs are their own IDs.
    private func accounts(in context: ModelContext) throws -> [SGDAccount] {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        let rows = try context.fetch(descriptor)
        let active = Set(rows.filter { !$0.isDeleted }.map(\.groupID))
        return rows.filter { active.contains($0.id) }
    }

    private static func context(_ container: ModelContainer) -> ModelContext {
        let result = ModelContext(container)
        result.autosaveEnabled = false
        return result
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    private static func safe(_ error: Error) -> Error {
        if error is CandidateReviewError || error is FinancialError || error is ManualTransactionError
            || error is BalanceGuardError { return error }
        if error is TranscriptionError { return CandidateReviewError.changed }
        return CandidateReviewError.persistenceFailed
    }
}
