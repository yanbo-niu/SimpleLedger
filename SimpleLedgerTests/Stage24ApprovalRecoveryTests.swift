import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Crash boundaries are simulated on test-owned stores. Every amount below is
/// an independent expectation; receipts, sources and ledger rows are re-read.
@MainActor
struct Stage24ApprovalRecoveryTests {
    private enum Failure: Error { case interrupted }
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    private struct Fixture {
        let sourceID: UUID
        let bankID: UUID
        let groupID: UUID
        let candidateIDs: [UUID]
        let request: CandidateApprovalRequest
    }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func seed(in store: ModelContainer, empty: Bool = false) throws -> Fixture {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "  午饭5.8，饮料2元。\n两个候选来自同一原文。  ",
                              createdAt: created, status: .needsReview)
        let bank = SGDAccount(name: "测试银行", type: .bank, initialBalanceCents: 10_000)
        let candidates: [ParsedTransactionCandidate] = empty ? [] : [Int64(-580), -200].enumerated().map { index, cents in
            ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
                type: .personalExpense, category: index == 0 ? .meal : .drinksAndSnacks,
                transactionDescription: index == 0 ? "午饭" : "饮料", actualAmountCents: cents,
                amountBasis: .sgd, paymentMethod: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: bank.id, deltaCents: cents)],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [])
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source),
                                          candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(bank)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (position, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                sourceRawEntryID: source.id, position: position))
        }
        try context.save()
        let request = try CandidateReviewStore().prepareApproval(groupID: parsed.id, expectedRevision: 0, in: store)
        return Fixture(sourceID: source.id, bankID: bank.id, groupID: parsed.id,
                       candidateIDs: candidates.map(\.id), request: request)
    }

    private func group(_ fixture: Fixture, in store: ModelContainer) throws -> PendingCandidateGroup {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>()).first { $0.id == fixture.groupID })
    }

    private func source(_ fixture: Fixture, in store: ModelContainer) throws -> RawEntry {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == fixture.sourceID })
    }

    private func ledger(in store: ModelContainer) throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func approvalCommitWithoutAcknowledgementReturnsPersistedReceiptAndDoesNotRepeatMovements() throws {
        let store = try container()
        let fixture = try seed(in: store)
        var saves = 0
        let interrupted = CandidateReviewStore(persist: { context in
            saves += 1
            try context.save()
            throw Failure.interrupted
        })
        let first = try interrupted.approve(fixture.request, in: store)
        #expect(first.wasAlreadyCompleted)
        #expect(first.transactionIDs.count == 2)
        for _ in 0..<5 {
            let replay = try CandidateReviewStore().approve(fixture.request, in: store)
            #expect(replay.wasAlreadyCompleted)
            #expect(replay.transactionIDs == first.transactionIDs)
        }
        #expect(saves == 1)
        #expect(Set(try ledger(in: store).map(\.id)) == Set(first.transactionIDs))
        #expect(try FinancialLedgerReader.load(in: store).balances[fixture.bankID] == 9220)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 780)
        #expect(try source(fixture, in: store).status == .succeeded)
        #expect(try source(fixture, in: store).linkedTransactionIDs == first.transactionIDs)
        #expect(try group(fixture, in: store).approvedCandidateIDs == fixture.candidateIDs)
        #expect(try group(fixture, in: store).approvalID == fixture.request.id)
    }

    @Test func interruptionBeforeCommitLeavesWholeGroupPendingAcrossDiskReopenThenRetryPostsOnce() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("before-commit.store")
        let fixture = try autoreleasepool {
            let store = try container(at: url)
            let fixture = try seed(in: store)
            let service = CandidateReviewStore(persist: { context in
                #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
                #expect(try ledger(in: store).isEmpty)
                throw Failure.interrupted
            })
            #expect(throws: CandidateReviewError.persistenceFailed) { try service.approve(fixture.request, in: store) }
            return fixture
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            #expect(try ledger(in: reopened).isEmpty)
            let pending = try #require(try PendingCandidateReader.load(sourceID: fixture.sourceID, in: reopened))
            #expect(!pending.isCompleted)
            #expect(pending.candidates.map(\.id) == fixture.candidateIDs)
            #expect(try group(fixture, in: reopened).hasNoApprovalReceipt)
            let raw = try source(fixture, in: reopened)
            #expect(raw.originalText == pending.source.originalText)
            #expect(raw.createdAt == created)
            #expect(raw.status == .needsReview)
            #expect(raw.linkedTransactionIDs.isEmpty)
            #expect(try FinancialLedgerReader.load(in: reopened).balances[fixture.bankID] == 10_000)
            _ = try CandidateReviewStore().approve(fixture.request, in: reopened)
        }
        let reopened = try container(at: url)
        let replay = try CandidateReviewStore().approve(fixture.request, in: reopened)
        #expect(replay.wasAlreadyCompleted)
        #expect(try ledger(in: reopened).count == 2)
        #expect(try FinancialLedgerReader.load(in: reopened).balances[fixture.bankID] == 9220)
        #expect(try FinancialLedgerReader.load(in: reopened).expenseCents == 780)
    }

    @Test func postCommitInterruptionAndRepeatedDiskLoadsPreserveTheSameReceiptAndOriginalText() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("after-commit.store")
        let saved = try autoreleasepool {
            let store = try container(at: url)
            let fixture = try seed(in: store)
            let service = CandidateReviewStore(persist: { context in try context.save(); throw Failure.interrupted })
            let result = try service.approve(fixture.request, in: store)
            return (fixture, result.transactionIDs, try group(fixture, in: store).approvedAt)
        }
        for _ in 0..<3 {
            try autoreleasepool {
                let reopened = try container(at: url)
                let snapshot = try #require(try PendingCandidateReader.load(sourceID: saved.0.sourceID, in: reopened))
                #expect(snapshot.isCompleted)
                #expect(snapshot.candidates.map(\.id) == saved.0.candidateIDs)
                let history = try #require(try RawEntryHistoryReader.load(in: reopened).first)
                #expect(history.filter == .approved)
                #expect(!history.canTranscribe)
                #expect(history.originalText == "  午饭5.8，饮料2元。\n两个候选来自同一原文。  ")
                #expect(history.createdAt == created)
                let replay = try CandidateReviewStore().approve(saved.0.request, in: reopened)
                #expect(replay.transactionIDs == saved.1)
                #expect(try group(saved.0, in: reopened).approvedAt == saved.2)
                #expect(Set(try ledger(in: reopened).map(\.id)) == Set(saved.1))
                #expect(try FinancialLedgerReader.load(in: reopened).balances[saved.0.bankID] == 9220)
                #expect(try FinancialLedgerReader.load(in: reopened).expenseCents == 780)
            }
        }
    }

    @Test func reentrantApprovalIsRejectedAtServiceBoundaryBeforeSaveAndReplayUsesReceipt() throws {
        let store = try container()
        let fixture = try seed(in: store)
        var calls = 0
        let service = CandidateReviewStore(persist: { context in
            calls += 1
            #expect(throws: CandidateReviewError.busy) {
                try CandidateReviewStore().approve(fixture.request, in: store)
            }
            #expect(try ledger(in: store).isEmpty)
            try context.save()
        })
        let result = try service.approve(fixture.request, in: store)
        #expect(!result.wasAlreadyCompleted)
        let replay = try service.approve(fixture.request, in: store)
        #expect(replay.wasAlreadyCompleted)
        #expect(replay.transactionIDs == result.transactionIDs)
        #expect(calls == 1)
        #expect(try ledger(in: store).count == 2)
        #expect(try FinancialLedgerReader.load(in: store).balances[fixture.bankID] == 9220)
    }

    @Test func anotherGroupsFailedApprovalCannotRollbackAnExistingApprovalOrItsBalance() throws {
        let store = try container()
        let first = try seed(in: store)
        let approved = try CandidateReviewStore().approve(first.request, in: store)
        let timestamp = try group(first, in: store).approvedAt
        let second = try seed(in: store)
        let failed = CandidateReviewStore(persist: { _ in throw Failure.interrupted })
        #expect(throws: CandidateReviewError.persistenceFailed) { try failed.approve(second.request, in: store) }
        #expect(Set(try ledger(in: store).map(\.id)) == Set(approved.transactionIDs))
        #expect(try group(first, in: store).hasValidCompletionReceipt)
        #expect(try group(first, in: store).approvedAt == timestamp)
        #expect(try source(first, in: store).status == .succeeded)
        #expect(try source(first, in: store).linkedTransactionIDs == approved.transactionIDs)
        #expect(try source(second, in: store).status == .needsReview)
        #expect(try group(second, in: store).hasNoApprovalReceipt)
        #expect(try FinancialLedgerReader.load(in: store).balances[first.bankID] == 9220)
        #expect(try FinancialLedgerReader.load(in: store).balances[second.bankID] == 10_000)
        _ = try CandidateReviewStore().approve(second.request, in: store)
        #expect(try ledger(in: store).count == 4)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 1560)
    }

    @Test func emptyCompletionCommittedWithoutAcknowledgementRemainsCompleteAfterReopen() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("no-posting.store")
        let fixture = try autoreleasepool {
            let store = try container(at: url)
            let fixture = try seed(in: store, empty: true)
            let service = CandidateReviewStore(persist: { context in try context.save(); throw Failure.interrupted })
            let completed = try service.approve(fixture.request, in: store)
            #expect(completed.wasAlreadyCompleted)
            #expect(completed.transactionIDs.isEmpty)
            return fixture
        }
        let reopened = try container(at: url)
        let replay = try CandidateReviewStore().approve(fixture.request, in: reopened)
        #expect(replay.wasAlreadyCompleted)
        #expect(replay.transactionIDs.isEmpty)
        #expect(try ledger(in: reopened).isEmpty)
        #expect(try source(fixture, in: reopened).status == .succeeded)
        #expect(try group(fixture, in: reopened).stateRaw == "completedWithoutPosting")
        #expect(try FinancialLedgerReader.load(in: reopened).balances[fixture.bankID] == 10_000)
    }

    @Test func deletingEveryPostedRowAndSourceCannotReviveApprovedTransactionsAfterDiskReopen() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("deleted-postings.store")
        let saved = try autoreleasepool {
            let store = try container(at: url)
            let fixture = try seed(in: store)
            let result = try CandidateReviewStore().approve(fixture.request, in: store)
            for id in result.transactionIDs { _ = try TransactionEditor().delete(id: id, in: store) }
            let records = try RawEntryHistoryReader.load(in: store)
            let deletion = RawEntryDeletionRequest(records: records, selectedIDs: [fixture.sourceID])
            _ = try RawEntryBatchDeleter().delete(deletion, in: store)
            return (fixture, result.transactionIDs)
        }
        let reopened = try container(at: url)
        for _ in 0..<3 {
            let result = try CandidateReviewStore().approve(saved.0.request, in: reopened)
            #expect(result.wasAlreadyCompleted)
            #expect(result.transactionIDs == saved.1)
            #expect(try ledger(in: reopened).isEmpty)
            #expect(try RawEntryHistoryReader.load(in: reopened).isEmpty)
        }
        #expect(try group(saved.0, in: reopened).approvedCandidateIDs == saved.0.candidateIDs)
        #expect(try PendingCandidateReader.load(sourceID: saved.0.sourceID, in: reopened)?.isCompleted == true)
        #expect(try FinancialLedgerReader.load(in: reopened).balances[saved.0.bankID] == 10_000)
        #expect(try FinancialLedgerReader.load(in: reopened).expenseCents == 0)
    }

    @Test func missingHistoricalTransactionReferenceBlocksPostingWithoutDiscardingCandidateEdits() throws {
        let store = try container()
        let fixture = try seed(in: store)
        let snapshot = try #require(try PendingCandidateReader.load(sourceID: fixture.sourceID, in: store))
        var edit = CandidateEditDraft(candidate: snapshot.candidates[0])
        edit.description = "用户已经修正的午饭"
        try CandidateReviewStore().saveCandidate(groupID: fixture.groupID, expectedRevision: 0, draft: edit, in: store)
        let request = try CandidateReviewStore().prepareApproval(groupID: fixture.groupID, expectedRevision: 1, in: store)
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let raw = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first)
        let missing = UUID()
        raw.linkedTransactionIDs = [missing]
        try context.save()
        #expect(throws: CandidateReviewError.changed) { try CandidateReviewStore().approve(request, in: store) }
        let preserved = try #require(try PendingCandidateReader.load(sourceID: fixture.sourceID, in: store))
        #expect(preserved.candidates[0].transactionDescription == "用户已经修正的午饭")
        #expect(preserved.revision == 1)
        #expect(!preserved.isCompleted)
        #expect(try source(fixture, in: store).linkedTransactionIDs == [missing])
        #expect(try ledger(in: store).isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).balances[fixture.bankID] == 10_000)
    }

    @Test func orphanCandidateForTheSameSourceBlocksApprovalWithoutDeletingAnySavedWork() throws {
        let store = try container()
        let fixture = try seed(in: store)
        let original = try #require(try PendingCandidateReader.load(sourceID: fixture.sourceID, in: store))
        let orphan = ParsedTransactionCandidate(id: UUID(), transactionDate: created,
            type: .personalExpense, category: .meal, transactionDescription: "保留的孤立候选",
            actualAmountCents: -100, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: "不得因组引用丢失而覆盖", sourceExcerpt: original.source.originalText,
            ambiguities: [])
        let context = ModelContext(store)
        context.autosaveEnabled = false
        context.insert(PendingTransactionCandidate(parsed: orphan, groupID: UUID(),
            sourceRawEntryID: fixture.sourceID, position: 0))
        try context.save()
        let service = CandidateReviewStore()
        #expect(throws: CandidateReviewError.changed) {
            try service.prepareApproval(groupID: fixture.groupID, expectedRevision: 0, in: store)
        }
        #expect(throws: CandidateReviewError.changed) { try service.approve(fixture.request, in: store) }
        let verification = ModelContext(store)
        verification.autosaveEnabled = false
        let rows = try verification.fetch(FetchDescriptor<PendingTransactionCandidate>())
        #expect(rows.count == 3)
        #expect(rows.first { $0.id == orphan.id }?.notes == "不得因组引用丢失而覆盖")
        #expect(try group(fixture, in: store).hasNoApprovalReceipt)
        #expect(try source(fixture, in: store).status == .needsReview)
        #expect(try source(fixture, in: store).originalText == original.source.originalText)
        #expect(try ledger(in: store).isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).balances[fixture.bankID] == 10_000)
    }
}
