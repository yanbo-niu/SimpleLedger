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

    @Test func incompleteGroupIsNotApprovableAndBatchConfirmsOnlyCompleteGroupsOnce() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580, -200], offset: 0, in: store)
        let b = try seed("B", actuals: [-300], offset: 60, in: store)
        let c = try seed("C", actuals: [-100, nil], offset: 120, in: store)
        let review = controller()
        review.load(sourceIDs: [a, b, c], in: store)
        #expect(review.group(for: a)?.isApprovable == true)
        #expect(review.group(for: b)?.isApprovable == true)
        #expect(review.group(for: c)?.isApprovable == false)
        #expect(review.group(for: c)?.blockReason == "第二笔待补充信息")

        // Confirming all three only posts the complete ones; C stays pending.
        let groups = [a, b, c].compactMap { review.group(for: $0) }
        #expect(review.confirm(groups, in: store) == 2)
        #expect(try transactionCount(in: store) == 3)
        #expect(try PendingCandidateReader.load(sourceID: c, in: store)?.isCompleted == false)
        #expect(review.lastApproval?.transactionCount == 3)

        // Replaying the same on-screen groups cannot post again.
        _ = review.confirm(groups.prefix(2).map { $0 }, in: store)
        #expect(try transactionCount(in: store) == 3)
        review.load(sourceIDs: [a, b, c], in: store)
        #expect(review.group(for: a) == nil && review.group(for: b) == nil)
    }

    @Test func staleGroupFailsWithoutAffectingOtherGroups() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580], offset: 0, in: store)
        let b = try seed("B", actuals: [-300], offset: 60, in: store)
        let review = controller()
        review.load(sourceIDs: [a, b], in: store)
        let groups = [a, b].compactMap { review.group(for: $0) }

        // B is edited after the cards were shown: its on-screen revision is stale.
        let group = try #require(review.group(for: b))
        var draft = CandidateEditDraft(candidate: group.snapshot.candidates[0])
        draft.description = "B 已修改"
        try reviewStore().saveCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                        draft: draft, in: store)

        #expect(review.confirm(groups, in: store) == 1)
        #expect(try transactionCount(in: store) == 1)
        #expect(review.resultMessage?.contains("1 条未入账，仍保留为待确认") == true)
        let stillPending = try #require(try PendingCandidateReader.load(sourceID: b, in: store))
        #expect(!stillPending.isCompleted)
        #expect(stillPending.candidates[0].transactionDescription == "B 已修改")
    }

    @Test func undoRemovesExactlyThePostedTransactionsAndReturnsGroupToPending() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580, -200], offset: 0, in: store)
        let review = controller()
        review.load(sourceIDs: [a], in: store)
        #expect(review.confirm(try #require(review.group(for: a)), in: store))
        #expect(try transactionCount(in: store) == 2)

        review.undoLastApproval(in: store)
        #expect(review.errorMessage == nil)
        #expect(try transactionCount(in: store) == 0)
        let pending = try #require(try PendingCandidateReader.load(sourceID: a, in: store))
        #expect(!pending.isCompleted)
        #expect(pending.candidates.count == 2)

        // Confirming again is a fresh approval that posts once.
        review.load(sourceIDs: [a], in: store)
        #expect(review.confirm(try #require(review.group(for: a)), in: store))
        #expect(try transactionCount(in: store) == 2)
    }

    @Test func undoIsRefusedAfterThePostedTransactionWasEdited() throws {
        let store = try container()
        let a = try seed("A", actuals: [-580], offset: 0, in: store)
        let review = controller()
        review.load(sourceIDs: [a], in: store)
        #expect(review.confirm(try #require(review.group(for: a)), in: store))

        let context = ModelContext(store)
        let posted = try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        posted.modifiedAt = posted.createdAt.addingTimeInterval(1)
        try context.save()

        review.undoLastApproval(in: store)
        #expect(review.errorMessage != nil)
        #expect(try transactionCount(in: store) == 1)
        #expect(try PendingCandidateReader.load(sourceID: a, in: store)?.isCompleted == true)
    }

    @Test func discardCompletesWithoutPostingAndNeedsConfirmation() throws {
        let store = try container()
        let a = try seed("A", actuals: [-100, nil], offset: 0, in: store)
        let review = controller()
        review.load(sourceIDs: [a], in: store)
        review.prepareDiscard([try #require(review.group(for: a))])
        #expect(review.showsDiscard)
        review.cancelConfirmations()
        review.discard(in: store)
        #expect(try PendingCandidateReader.load(sourceID: a, in: store)?.isCompleted == false)

        review.prepareDiscard([try #require(review.group(for: a))])
        review.discard(in: store)
        let done = try #require(try PendingCandidateReader.load(sourceID: a, in: store))
        #expect(done.isCompleted)
        #expect(done.postedTransactionIDs.isEmpty)
        #expect(try transactionCount(in: store) == 0)
    }

    @Test func filledFieldClearsItsOwnReminderWithoutExplicitResolution() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "午饭", createdAt: created, status: .needsReview)
        // Stored reminder from the parser: category missing.
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
            type: .personalExpense, category: nil, transactionDescription: "午饭",
            actualAmountCents: -580, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: "午饭", ambiguities: ["请确认个人收支分类。"])
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source),
                                          candidates: [candidate], ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: source.id, position: 0))
        try context.save()

        let review = controller()
        review.load(sourceIDs: [source.id], in: store)
        let group = try #require(review.group(for: source.id))
        #expect(!group.isApprovable)
        var draft = CandidateEditDraft(candidate: group.snapshot.candidates[0])
        draft.category = .meal
        try reviewStore().saveCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                        draft: draft, in: store)
        review.load(sourceIDs: [source.id], in: store)
        #expect(review.group(for: source.id)?.isApprovable == true)
    }

    @Test func inlineAmountFillsRMBEquivalentAsExpense() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "奶茶用微信人民币付的", createdAt: created, status: .needsReview)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
            type: .personalExpense, category: .drinksAndSnacks, transactionDescription: "奶茶",
            actualAmountCents: nil, amountBasis: .missingSGDEquivalent, paymentMethod: .rmb, movements: [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: "奶茶用微信人民币付的",
            ambiguities: ["请提供明确的 SGD 等值，不能自动换汇。"])
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source),
                                          candidates: [candidate], ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: source.id, position: 0))
        try context.save()

        let review = controller()
        review.load(sourceIDs: [source.id], in: store)
        let group = try #require(review.group(for: source.id))
        #expect(review.fixItems(for: group).contains { if case .amount = $0 { true } else { false } })
        review.fillAmount("4.20", candidateID: candidate.id, in: group, container: store)
        review.load(sourceIDs: [source.id], in: store)
        let filled = try #require(review.group(for: source.id))
        #expect(filled.isApprovable)
        #expect(filled.snapshot.candidates[0].actualAmountCents == -420)
        #expect(filled.snapshot.candidates[0].movements.isEmpty)
    }
}
