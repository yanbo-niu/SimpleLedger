import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct Stage24WorkflowRecoveryTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)
    private let recoveredAt = Date(timeIntervalSince1970: 1_793_562_333.375)
    private enum Failure: Error { case injected }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let config = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func writer(_ store: ModelContainer) -> ModelContext {
        let result = ModelContext(store)
        result.autosaveEnabled = false
        return result
    }

    @discardableResult
    private func insertRaw(in store: ModelContainer, status: RawEntryStatus = .processing,
                           token: UUID? = UUID(), links: [UUID] = [], error: String? = nil) throws -> UUID {
        let context = writer(store)
        let raw = RawEntry(originalText: "  原文完整保留\n今天午饭5.80，饮料2元  ", createdAt: created,
                           status: status, linkedTransactionIDs: links, errorMessage: error)
        raw.transcriptionAttemptID = token
        context.insert(raw)
        try context.save()
        return raw.id
    }

    private func raw(_ id: UUID, in context: ModelContext) throws -> RawEntry {
        try #require(try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id })).first)
    }

    private func parsed(_ raw: RawEntry, count: Int = 2) -> ParsedCandidateGroup {
        let source = RawEntrySourceSnapshot(raw)
        return ParsedCandidateGroup(id: UUID(), source: source,
            candidates: (0..<count).map { index in
                ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
                    type: .personalExpense, category: .meal, transactionDescription: "候选 \(index)",
                    actualAmountCents: index == 0 ? -580 : -200, amountBasis: .sgd, paymentMethod: nil,
                    movements: [], merchantOrLocation: nil, notes: "用户备注 \(index)",
                    sourceExcerpt: source.originalText, ambiguities: [])
            }, ambiguities: [])
    }

    @discardableResult
    private func seedGroup(_ sourceID: UUID, in store: ModelContainer, count: Int = 2) throws -> UUID {
        let context = writer(store)
        let value = parsed(try raw(sourceID, in: context), count: count)
        context.insert(PendingCandidateGroup(parsed: value, createdAt: created))
        for (position, candidate) in value.candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: value.id,
                                                       sourceRawEntryID: sourceID, position: position))
        }
        try context.save()
        return value.id
    }

    private func group(_ id: UUID, in context: ModelContext) throws -> PendingCandidateGroup {
        try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.id == id })).first)
    }

    @Test func staleProcessingWithAndWithoutTokenRecoversOnceWithoutTouchingTextOrLedger() throws {
        let store = try container()
        let first = try insertRaw(in: store)
        let second = try insertRaw(in: store, token: nil)
        let before = try FinancialLedgerReader.load(in: store)
        let report = try WorkflowRecovery.recover(in: store, now: recoveredAt)
        #expect(Set(report.recoveredSourceIDs) == [first, second])
        #expect(report.failedSourceIDs.isEmpty)
        for id in [first, second] {
            let value = try raw(id, in: writer(store))
            #expect(value.status == .failed)
            #expect(value.transcriptionAttemptID == nil)
            #expect(value.originalText == "  原文完整保留\n今天午饭5.80，饮料2元  ")
            #expect(value.createdAt == created)
            #expect(value.updatedAt == recoveredAt)
            #expect(value.errorMessage == WorkflowRecovery.interruptedMessage)
        }
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs.isEmpty)
        #expect(try raw(first, in: writer(store)).updatedAt == recoveredAt)
        #expect(try FinancialLedgerReader.load(in: store) == before)
    }

    @Test func activeOwnershipIsUntouchedAndRecoveryCanTargetOnlyExplicitSources() throws {
        let store = try container()
        let token = UUID()
        let active = try insertRaw(in: store, token: token)
        let selected = try insertRaw(in: store)
        let excluded = try insertRaw(in: store)
        let report = try WorkflowRecovery.recover(in: store, activeAttemptIDs: [token],
                                                 sourceIDs: [active, selected], now: recoveredAt)
        #expect(report.recoveredSourceIDs == [selected])
        #expect(try raw(active, in: writer(store)).transcriptionAttemptID == token)
        #expect(try raw(active, in: writer(store)).updatedAt == created)
        #expect(try raw(excluded, in: writer(store)).status == .processing)
    }

    @Test func inactiveTokenOnFailedOriginalIsClearedWithoutDiscardingRecoverableError() throws {
        let store = try container()
        let source = try insertRaw(in: store, status: .failed, error: "网络断开，请主动重试。")
        let report = try WorkflowRecovery.recover(in: store, now: recoveredAt)
        #expect(report.recoveredSourceIDs == [source])
        let value = try raw(source, in: writer(store))
        #expect(value.status == .failed)
        #expect(value.errorMessage == "网络断开，请主动重试。")
        #expect(value.transcriptionAttemptID == nil)
        #expect(try RawEntryHistoryReader.load(in: store).first?.canTranscribe == true)
    }

    @Test func durablePendingGroupWinsOverFailureAndRetainsEditedCandidatesAndRevision() throws {
        let store = try container()
        let source = try insertRaw(in: store, status: .failed, error: "丢失保存响应")
        let groupID = try seedGroup(source, in: store)
        let edit = writer(store)
        let stored = try group(groupID, in: edit)
        stored.revision = 7
        let rows = try edit.fetch(FetchDescriptor<PendingTransactionCandidate>()).sorted { $0.position < $1.position }
        rows[0].transactionDescription = "用户修改后的午饭"
        rows[0].actualAmountCents = -850
        rows[0].notes = "不能被重试覆盖"
        try edit.save()
        let candidateIDs = rows.map(\.id)
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs == [source])
        let loaded = try #require(try PendingCandidateReader.load(sourceID: source, in: store))
        #expect(loaded.revision == 7)
        #expect(loaded.candidates.map(\.id) == candidateIDs)
        #expect(loaded.candidates[0].transactionDescription == "用户修改后的午饭")
        #expect(loaded.candidates[0].actualAmountCents == -850)
        #expect(loaded.candidates[0].notes == "不能被重试覆盖")
        #expect(try raw(source, in: writer(store)).status == .needsReview)
        #expect(try raw(source, in: writer(store)).errorMessage == nil)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func legacySuccessWithMissingPostingReferencesCannotBecomeApprovableThroughRecovery() throws {
        let store = try container()
        let source = try insertRaw(in: store, status: .succeeded, token: nil)
        let groupID = try seedGroup(source, in: store)
        let before = try #require(try PendingCandidateReader.load(sourceID: source, in: store))
        let report = try WorkflowRecovery.recover(in: store, now: recoveredAt)
        #expect(report.recoveredSourceIDs == [source])
        let original = try raw(source, in: writer(store))
        #expect(original.status == .succeeded)
        #expect(original.errorMessage == WorkflowRecovery.reviewMessage)
        #expect(original.linkedTransactionIDs.isEmpty)
        #expect(original.originalText == "  原文完整保留\n今天午饭5.80，饮料2元  ")
        #expect(original.createdAt == created)
        #expect(throws: CandidateReviewError.changed) {
            try CandidateReviewStore().prepareApproval(groupID: groupID, expectedRevision: 0, in: store)
        }
        let forgedRequest = CandidateApprovalRequest(groupID: groupID, revision: 0,
                                                    candidateIDs: before.candidates.map(\.id))
        #expect(throws: CandidateReviewError.changed) {
            try CandidateReviewStore().approve(forgedRequest, in: store)
        }
        let after = try #require(try PendingCandidateReader.load(sourceID: source, in: store))
        #expect(after.candidates.map(\.id) == before.candidates.map(\.id))
        #expect(after.candidates.map(\.actualAmountCents) == [-580, -200])
        #expect(after.revision == before.revision)
        #expect(!after.isCompleted)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs.isEmpty)
    }

    @Test func validApprovalRestoresSourceStatusAndHistoricalIDsWithoutRecreatingDeletedTransactions() throws {
        let store = try container()
        let source = try insertRaw(in: store, status: .needsReview, token: nil)
        let groupID = try seedGroup(source, in: store)
        let approval = CandidateReviewStore()
        let request = try approval.prepareApproval(groupID: groupID, expectedRevision: 0, in: store)
        let result = try approval.approve(request, in: store)
        let edit = writer(store)
        for row in try edit.fetch(FetchDescriptor<LedgerTransaction>()) { edit.delete(row) }
        let original = try raw(source, in: edit)
        let historicalID = UUID()
        original.status = .processing
        original.transcriptionAttemptID = UUID()
        original.linkedTransactionIDs = [historicalID]
        original.errorMessage = "过时错误"
        try edit.save()
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs == [source])
        let recovered = try raw(source, in: writer(store))
        #expect(recovered.status == .succeeded)
        #expect(recovered.linkedTransactionIDs == [historicalID] + result.transactionIDs)
        #expect(recovered.errorMessage == nil)
        #expect(recovered.transcriptionAttemptID == nil)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try approval.approve(request, in: store).wasAlreadyCompleted)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs.isEmpty)
    }

    @Test func emptyCompletionReceiptRecoversWithoutFabricatingZeroTransaction() throws {
        let store = try container()
        let source = try insertRaw(in: store, status: .needsReview, token: nil)
        let groupID = try seedGroup(source, in: store, count: 0)
        let service = CandidateReviewStore()
        _ = try service.approve(service.prepareApproval(groupID: groupID, expectedRevision: 0, in: store), in: store)
        let edit = writer(store)
        let original = try raw(source, in: edit)
        original.status = .failed
        original.errorMessage = "过时失败"
        try edit.save()
        _ = try WorkflowRecovery.recover(in: store)
        let history = try #require(try RawEntryHistoryReader.load(in: store).first)
        #expect(history.completedWithoutPosting)
        #expect(history.hasValidCompletionReceipt)
        #expect(try raw(source, in: writer(store)).status == .succeeded)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func missingCandidateAndPartialReceiptAreProtectedInsteadOfBeingRetried() throws {
        let store = try container()
        let missing = try insertRaw(in: store)
        let partial = try insertRaw(in: store)
        let missingGroup = try seedGroup(missing, in: store)
        let partialGroup = try seedGroup(partial, in: store)
        let edit = writer(store)
        let missingRows = try edit.fetch(FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { $0.groupID == missingGroup }))
        edit.delete(try #require(missingRows.first))
        try group(partialGroup, in: edit).approvalID = UUID()
        try edit.save()
        let countBefore = try writer(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>())
        let report = try WorkflowRecovery.recover(in: store)
        #expect(Set(report.recoveredSourceIDs) == [missing, partial])
        for id in [missing, partial] {
            let value = try raw(id, in: writer(store))
            #expect(value.status == .needsReview)
            #expect(value.transcriptionAttemptID == nil)
            #expect(value.errorMessage == WorkflowRecovery.reviewMessage)
        }
        #expect(try writer(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == countBefore)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func orphanCandidatesAndHistoricalMissingTransactionsBlockUnsafeRetryWithoutDataLoss() throws {
        let store = try container()
        let orphan = try insertRaw(in: store, status: .notTranscribed, token: nil)
        let historicalID = UUID()
        let linked = try insertRaw(in: store, links: [historicalID])
        let edit = writer(store)
        let value = parsed(try raw(orphan, in: edit), count: 1)
        edit.insert(PendingTransactionCandidate(parsed: value.candidates[0], groupID: value.id,
                                                sourceRawEntryID: orphan, position: 0))
        try edit.save()
        _ = try WorkflowRecovery.recover(in: store)
        #expect(try raw(orphan, in: writer(store)).status == .needsReview)
        #expect(try raw(linked, in: writer(store)).status == .needsReview)
        #expect(try raw(linked, in: writer(store)).linkedTransactionIDs == [historicalID])
        #expect(try writer(store).fetchCount(FetchDescriptor<RawEntry>()) == 2)
        #expect(try writer(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 1)
        #expect(try writer(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
    }

    @Test func missingSourceIsReportedAndRetainedRatherThanRecreatedOrDeleted() throws {
        let store = try container()
        let source = try insertRaw(in: store)
        let groupID = try seedGroup(source, in: store)
        let edit = writer(store)
        edit.delete(try raw(source, in: edit))
        try edit.save()
        let report = try WorkflowRecovery.recover(in: store)
        #expect(report.orphanSourceIDs == [source])
        #expect(report.recoveredSourceIDs.isEmpty)
        #expect(try writer(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(try group(groupID, in: writer(store)).originalText == "  原文完整保留\n今天午饭5.80，饮料2元  ")
        #expect(try writer(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 2)
    }

    @Test func mismatchedSourceAndExtraUnmappedCandidateStayProtectedWithoutRewritingSnapshots() throws {
        let store = try container()
        let mismatched = try insertRaw(in: store)
        let extra = try insertRaw(in: store)
        let edit = writer(store)
        let original = try raw(mismatched, in: edit)
        let differentSource = RawEntrySourceSnapshot(id: mismatched, originalText: "另一份来源快照", createdAt: created)
        let wrong = ParsedCandidateGroup(id: UUID(), source: differentSource, candidates: [], ambiguities: [])
        edit.insert(PendingCandidateGroup(parsed: wrong))
        try edit.save()
        _ = try seedGroup(extra, in: store)
        let append = writer(store)
        let detached = parsed(try raw(extra, in: append), count: 1)
        append.insert(PendingTransactionCandidate(parsed: detached.candidates[0], groupID: UUID(),
                                                  sourceRawEntryID: extra, position: 0))
        try append.save()
        let report = try WorkflowRecovery.recover(in: store)
        #expect(Set(report.recoveredSourceIDs) == [mismatched, extra])
        #expect(try raw(mismatched, in: writer(store)).originalText == original.originalText)
        #expect(try group(wrong.id, in: writer(store)).originalText == "另一份来源快照")
        for id in [mismatched, extra] {
            #expect(try raw(id, in: writer(store)).errorMessage == WorkflowRecovery.reviewMessage)
        }
        #expect(try writer(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 3)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func reverseFormalSourcePreventsRetryAndPreservesExistingFinancialValues() throws {
        let store = try container()
        let source = try insertRaw(in: store)
        let edit = writer(store)
        let transaction = LedgerTransaction(transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "已有正式记录", amountCents: 1234, originalInput: "保留")
        try transaction.setFinancials(TransactionFinancials(actualAmountCents: -1234, movements: [], paymentMethod: nil),
                                      state: .approved)
        transaction.preserveRawEntrySource(RawEntrySourceSnapshot(try raw(source, in: edit)))
        edit.insert(transaction)
        try edit.save()
        let before = try FinancialLedgerReader.load(in: store)
        _ = try WorkflowRecovery.recover(in: store)
        let recovered = try raw(source, in: writer(store))
        #expect(recovered.status == .needsReview)
        #expect(recovered.errorMessage == WorkflowRecovery.reviewMessage)
        #expect(recovered.linkedTransactionIDs.isEmpty)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try writer(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func unrelatedRecoveryFailureDoesNotRollbackSuccessOrValidApprovalAndCanBeRetried() throws {
        let store = try container()
        let failed = try insertRaw(in: store)
        let succeeded = try insertRaw(in: store)
        let approved = try insertRaw(in: store, status: .needsReview, token: nil)
        let groupID = try seedGroup(approved, in: store)
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: groupID, expectedRevision: 0, in: store)
        let result = try service.approve(request, in: store)
        let financialBefore = try FinancialLedgerReader.load(in: store)
        let report = try WorkflowRecovery.recover(in: store, now: recoveredAt) { context in
            if try raw(failed, in: context).status == .failed { throw Failure.injected }
            try context.save()
        }
        #expect(report.failedSourceIDs == [failed])
        #expect(report.recoveredSourceIDs == [succeeded])
        #expect(try raw(failed, in: writer(store)).status == .processing)
        #expect(try raw(succeeded, in: writer(store)).status == .failed)
        #expect(try raw(approved, in: writer(store)).status == .succeeded)
        #expect(try group(groupID, in: writer(store)).postedTransactionIDs == result.transactionIDs)
        #expect(try FinancialLedgerReader.load(in: store) == financialBefore)
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs == [failed])
        #expect(try FinancialLedgerReader.load(in: store) == financialBefore)
    }

    @Test func recoveryRecognizesCommittedSaveWithLostAcknowledgementAndIgnoresExternalDrafts() throws {
        let store = try container()
        let source = try insertRaw(in: store)
        let external = writer(store)
        external.insert(RawEntry(originalText: "尚未保存的其他草稿"))
        let report = try WorkflowRecovery.recover(in: store, now: recoveredAt) { context in
            try context.save()
            throw Failure.injected
        }
        #expect(report.recoveredSourceIDs == [source])
        #expect(report.failedSourceIDs.isEmpty)
        #expect(try writer(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        #expect(external.hasChanges)
        #expect(try WorkflowRecovery.recover(in: store).recoveredSourceIDs.isEmpty)
        external.rollback()
    }

    @Test func diskReopenRecoversInterruptedClaimsOnceAndKeepsLegacyEvidenceUnchanged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage24-recovery.store")
        let ids = try autoreleasepool {
            let store = try container(at: url)
            let interrupted = try insertRaw(in: store)
            let legacy = try insertRaw(in: store, status: .succeeded, token: nil, links: [UUID()], error: "历史错误")
            return (interrupted, legacy)
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            let report = try WorkflowRecovery.recover(in: reopened, now: recoveredAt)
            #expect(report.recoveredSourceIDs == [ids.0])
            #expect(try raw(ids.1, in: writer(reopened)).status == .succeeded)
            #expect(try raw(ids.1, in: writer(reopened)).errorMessage == "历史错误")
            #expect(try raw(ids.1, in: writer(reopened)).updatedAt == created)
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            #expect(try WorkflowRecovery.recover(in: reopened).recoveredSourceIDs.isEmpty)
            #expect(try raw(ids.0, in: writer(reopened)).updatedAt == recoveredAt)
            #expect(try raw(ids.0, in: writer(reopened)).createdAt == created)
            #expect(try writer(reopened).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            #expect(try RawEntryHistoryReader.load(in: reopened).first { $0.id == ids.1 }?.canTranscribe == false)
        }
    }
}
