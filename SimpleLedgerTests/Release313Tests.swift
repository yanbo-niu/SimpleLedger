import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.13 Beta 版聊天：改成未指定账户后卡片马上能点；不记最后一句时不提已经记好的。
@MainActor
@Suite(.serialized)
final class Release313Tests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Release313-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open() throws -> ModelContainer {
        try StoreUpgrader.openContainer(StoreBackupMaker.configuration(folder.appendingPathComponent("ledger.store")))
    }

    private func account(in store: ModelContainer) throws -> UUID {
        var draft = AccountDraft(defaultCurrency: "SGD")
        draft.name = "DBS"
        try draft.setType(.bank)
        for line in draft.lines { draft.setBalanceText("1000", for: line.id) }
        return try #require(try AccountSaver().save(draft, in: store))
    }

    @discardableResult
    private func pending(_ text: String, account: UUID, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let source = RawEntry(originalText: text, createdAt: .now.addingTimeInterval(-60), status: .needsReview)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: LedgerClock.today, type: .personalExpense, category: .meal,
            transactionDescription: text, actualAmountCents: -950, amountBasis: .sgd, paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: account, deltaCents: -950)], merchantOrLocation: nil, notes: nil,
            sourceExcerpt: text, ambiguities: [], currency: "SGD")
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: [candidate],
                                          ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id, sourceRawEntryID: source.id, position: 0))
        try context.save()
        return source.id
    }

    @Test func leavingTheAccountOpenInTheEditorKeepsTheCardUsable() throws {
        let store = try open()
        let id = try pending("午饭", account: account(in: store), in: store)
        let chat = ChatController(hasKey: { true })
        chat.reveals.watch(true)
        chat.load(in: store)
        #expect(chat.question == nil && !chat.reveals.isBusy)
        let group = try #require(chat.review.group(for: id))
        chat.open(group.snapshot.candidates[0], in: group)
        let session = try #require(chat.review.editingSession)
        var draft = session.draft
        draft.selectPayment(nil)
        try CandidateReviewStore().saveCandidate(groupID: session.groupID, expectedRevision: session.revision, draft: draft, in: store)
        chat.editorClosed(in: store)
        #expect(chat.review.groups.first?.snapshot.candidates.first?.movements.isEmpty == true)
        #expect(chat.question == nil && chat.timeline.items().contains(.card))
        #expect(!chat.reveals.isBusy, "The card was there before: a tap must reach it.")
        #expect(chat.changed.count == 1)
        chat.agree(in: store)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func leavingOutTheLastSentenceAfterAgreeingToAnother() throws {
        let store = try open()
        let dbs = try account(in: store)
        try pending("午饭", account: dbs, in: store)
        let chat = ChatController(hasKey: { true })
        chat.load(in: store)
        chat.agree(in: store)
        let tea = try pending("奶茶", account: dbs, in: store)
        chat.load(in: store)
        let group = try #require(chat.review.group(for: tea))
        chat.open(group.snapshot.candidates[0], in: group)
        try chat.skipRecord(in: store)
        chat.editorClosed(in: store)
        // The last word is about that sentence alone; the other stays posted.
        #expect(chat.talk.last?.kind == .skipped && chat.talk.last?.noteIDs == [tea])
        #expect(chat.timeline.untranscribedIDs == [tea])
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }
}
