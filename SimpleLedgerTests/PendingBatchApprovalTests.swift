import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Batch and swipe approval in the 2.0 history page reuse the existing review
/// store. These tests pin the safety contract: incomplete groups are never
/// approvable, each group posts once and atomically, and cancelled or stale
/// confirmations write nothing.
@MainActor
struct PendingBatchApprovalTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func controller() -> PendingReviewController {
        PendingReviewController(store: reviewStore())
    }

    private func reviewStore() -> CandidateReviewStore {
        CandidateReviewStore(
            paymentMemory: PaymentPreferenceStore(settings: PaymentHabitSettings(
                defaults: UserDefaults(suiteName: "batch-\(UUID())")!)),
            summaries: CandidateSummaryStore(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("batch-\(UUID()).json")))
    }

    /// Seeds one pending original with candidates; `actual == nil` leaves one incomplete.
    @discardableResult
    private func seed(_ text: String, actuals: [Int64?], offset: TimeInterval,
                      in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: text, createdAt: created.addingTimeInterval(offset), status: .needsReview)
        let snapshot = RawEntrySourceSnapshot(source)
        let candidates = actuals.enumerated().map { index, actual in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
                type: .personalExpense, category: .meal, transactionDescription: "\(text) \(index)",
                actualAmountCents: actual, amountBasis: .sgd, paymentMethod: nil, movements: [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: text,
                ambiguities: actual == nil ? ["缺少 SGD 金额"] : [])
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: snapshot, candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        for (index, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return source.id
    }

    private func transactionCount(in store: ModelContainer) throws -> Int {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor).count
    }

    @Test func incompleteGroupIsNotApprovableAndBatchApprovesOnlyCompleteGroupsOnce() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580, -200], offset: 0, in: store)
        let b = try seed("B", actuals: [-300], offset: 60, in: store)
        let c = try seed("C", actuals: [-100, nil], offset: 120, in: store)
        let review = controller()
        review.load(sourceIDs: [a, b, c], in: store)
        #expect(review.group(for: a)?.isApprovable == true)
        #expect(review.group(for: b)?.isApprovable == true)
        #expect(review.group(for: c)?.isApprovable == false)
        #expect(review.group(for: c)?.blockReason == "候选二需要补充")

        // Preparing and cancelling writes nothing.
        review.prepareBatch(sourceIDs: [a, b, c], in: store)
        let batch = try #require(review.pendingBatch)
        #expect(batch.groupCount == 2)
        #expect(batch.candidateCount == 3)
        review.cancelConfirmations()
        #expect(review.approveBatch(batch, in: store) == 0, "A cancelled confirmation cannot be replayed.")
        #expect(try transactionCount(in: store) == 0)

        review.prepareBatch(sourceIDs: [a, b, c], in: store)
        let confirmed = try #require(review.pendingBatch)
        #expect(review.approveBatch(confirmed, in: store) == 2)
        #expect(try transactionCount(in: store) == 3)
        #expect(review.resultMessage == "已批准 2 组，已入账。")

        // Replaying the consumed confirmation or re-preparing cannot post again.
        #expect(review.approveBatch(confirmed, in: store) == 0)
        review.load(sourceIDs: [a, b, c], in: store)
        #expect(review.group(for: a) == nil && review.group(for: b) == nil)
        review.prepareBatch(sourceIDs: [a, b], in: store)
        #expect(review.pendingBatch == nil)
        #expect(try transactionCount(in: store) == 3)
        #expect(try PendingCandidateReader.load(sourceID: c, in: store)?.isCompleted == false)
    }

    @Test func staleBatchFailsPerGroupWithoutAffectingOtherGroups() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580], offset: 0, in: store)
        let b = try seed("B", actuals: [-300], offset: 60, in: store)
        let review = controller()
        review.load(sourceIDs: [a, b], in: store)
        review.prepareBatch(sourceIDs: [a, b], in: store)
        let batch = try #require(review.pendingBatch)

        // B is edited after confirmation was prepared: its frozen revision is stale.
        let group = try #require(review.group(for: b))
        var draft = CandidateEditDraft(candidate: group.snapshot.candidates[0])
        draft.description = "B 已修改"
        try reviewStore().saveCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                           draft: draft, in: store)

        #expect(review.approveBatch(batch, in: store) == 1)
        #expect(try transactionCount(in: store) == 1)
        #expect(review.resultMessage?.contains("1 组未批准，仍保留待确认") == true)
        let stillPending = try #require(try PendingCandidateReader.load(sourceID: b, in: store))
        #expect(!stillPending.isCompleted)
        #expect(stillPending.candidates[0].transactionDescription == "B 已修改")
    }

    @Test func singleApprovalRequiresThePreparedConfirmation() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580], offset: 0, in: store)
        let review = controller()
        review.load(sourceIDs: [a], in: store)
        review.prepareApproval(try #require(review.group(for: a)), in: store)
        let request = try #require(review.pendingApproval)
        #expect(review.showsApproval)
        review.cancelConfirmations()
        review.approve(request, in: store)
        #expect(try transactionCount(in: store) == 0, "No write without the live confirmation.")

        review.prepareApproval(try #require(review.group(for: a)), in: store)
        let confirmed = try #require(review.pendingApproval)
        review.approve(confirmed, in: store)
        review.approve(confirmed, in: store)
        #expect(try transactionCount(in: store) == 1)
    }
}
