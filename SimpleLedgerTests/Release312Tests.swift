import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.12 Beta 版聊天：点卡片里的一笔来改、不记这笔、不重复入账、重开还在、回复只出现一次。
@MainActor
@Suite(.serialized)
final class Release312Tests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Release312-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open() throws -> ModelContainer {
        try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
    }

    private func loaded(_ store: ModelContainer, isWatched: Bool = false) -> ChatController {
        let chat = ChatController(hasKey: { true })
        chat.reveals.watch(isWatched)
        chat.load(in: store)
        return chat
    }

    @discardableResult
    private func pending(_ text: String, _ amounts: [Int64], minutesAgo: Double = 5, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let source = RawEntry(originalText: text, createdAt: .now.addingTimeInterval(-minutesAgo * 60), status: .needsReview)
        let parsed = parsed(text, amounts, source: RawEntrySourceSnapshot(source))
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (index, candidate) in parsed.candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return source.id
    }

    private func parsed(_ text: String, _ amounts: [Int64], source: RawEntrySourceSnapshot) -> ParsedCandidateGroup {
        ParsedCandidateGroup(id: UUID(), source: source, candidates: amounts.enumerated().map { index, amount in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: LedgerClock.today, type: .personalExpense, category: .meal,
                transactionDescription: "\(text) \(index)", actualAmountCents: amount, amountBasis: .sgd,
                paymentMethod: nil, movements: [], merchantOrLocation: nil, notes: nil, sourceExcerpt: text,
                ambiguities: [], currency: "SGD")
        }, ambiguities: [])
    }

    private func ledger(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }
    private func names(_ chat: ChatController) -> [String] {
        chat.review.groups.flatMap(\.snapshot.candidates).map(\.transactionDescription)
    }
    private func hasCard(_ chat: ChatController) -> Bool { chat.timeline.items().contains(.card) }

    private func open(_ index: Int, of source: UUID, _ chat: ChatController) throws -> CandidateEditingSession {
        let group = try #require(chat.review.group(for: source))
        chat.open(group.snapshot.candidates[index], in: group)
        return try #require(chat.review.editingSession)
    }

    private func skip(_ index: Int, of source: UUID, _ chat: ChatController, in store: ModelContainer) throws {
        _ = try open(index, of: source, chat)
        #expect(chat.skipMessage != nil)
        try chat.skipRecord(in: store)
        chat.editorClosed(in: store)
    }

    // MARK: Editing from the card

    @Test func aRowOpensTheEditorAndOnlySavingChangesIt() throws {
        let store = try open()
        let id = try pending("午饭", [-950, -450], in: store)
        let chat = loaded(store)
        let session = try open(0, of: id, chat)
        #expect(session.draft.description == "午饭 0")
        // Cancelled.
        chat.editorClosed(in: store)
        #expect(chat.review.groups.first?.snapshot.candidates.map(\.actualAmountCents) == [-950, -450])
        #expect(chat.changed.count == 0)

        _ = try open(0, of: id, chat)
        var draft = session.draft
        draft.actualAmountText = "-12.50"
        try CandidateReviewStore().saveCandidate(groupID: session.groupID, expectedRevision: session.revision, draft: draft, in: store)
        chat.editorClosed(in: store)
        #expect(chat.review.groups.first?.snapshot.candidates.map(\.actualAmountCents) == [-1_250, -450])
        #expect(chat.changed.id == session.draft.id && chat.changed.count == 1)
        #expect(hasCard(chat) && chat.question == nil)
        #expect(try ledger(store).isEmpty, "Nothing is recorded before 同意.")
    }

    @Test func theEditorOffersToSkipOnlyFromTheCard() throws {
        let store = try open()
        try pending("午饭", [], in: store)
        let chat = loaded(store)
        chat.add(to: try #require(chat.review.groups.first))
        #expect(chat.skipMessage == nil)
        #expect(throws: CandidateReviewError.self) { try chat.skipRecord(in: store) }
    }

    // MARK: 不记这笔

    @Test func skippingOneOfSeveralKeepsTheOthersAndRecordsThemOnce() throws {
        let store = try open()
        let id = try pending("午饭和奶茶", [-950, -450, -300], in: store)
        let chat = loaded(store)
        try skip(1, of: id, chat, in: store)
        #expect(names(chat) == ["午饭和奶茶 0", "午饭和奶茶 2"] && chat.candidateCount == 2 && hasCard(chat))
        // Its other records are still waiting, so it cannot be transcribed again.
        #expect(chat.timeline.untranscribedIDs.isEmpty)
        chat.agree(in: store)
        #expect(Set(try ledger(store).map(\.actualAmountCents)) == [-950, -300])
        #expect(chat.timeline.untranscribedIDs.isEmpty && chat.timeline.noteIDs == [id])
        // Nor after a restart and its recovery.
        _ = try WorkflowRecovery.recover(in: store)
        #expect(loaded(store).timeline.untranscribedIDs.isEmpty)
        #expect(try ledger(store).count == 2)
    }

    @Test func skippingTheOnlyRecordOfASentenceMakesItUntranscribedAgain() async throws {
        let store = try open()
        let lunch = try pending("午饭", [-950], minutesAgo: 5, in: store)
        let tea = try pending("奶茶", [-450], minutesAgo: 4, in: store)
        let chat = loaded(store)
        try skip(0, of: tea, chat, in: store)
        #expect(chat.candidateCount == 1 && hasCard(chat) && !chat.talk.contains { $0.kind == .skipped })
        #expect(chat.timeline.untranscribedIDs == [tea])
        let context = ModelContext(store)
        #expect(try context.fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 1)
        _ = try WorkflowRecovery.recover(in: store)
        chat.agree(in: store)
        #expect(try ledger(store).map(\.sourceRawEntryID) == [lunch])

        // It can be transcribed like a new one, and is recorded once.
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in self.parsed("奶茶", [-450], source: source) },
                                              modelID: { AIProvider.openAI.defaultModel })
        await transcriber.transcribe(ids: [tea], in: store)
        chat.load(in: store)
        #expect(chat.candidateCount == 1 && hasCard(chat))
        chat.agree(in: store)
        #expect(Set(try ledger(store).map(\.sourceRawEntryID)) == [lunch, tea])
        #expect(try ledger(store).count == 2)
    }

    @Test func withoutAnyRecordLeftTheCardBecomesALastWord() throws {
        let store = try open()
        let id = try pending("午饭和奶茶", [-950, -450], in: store)
        let chat = loaded(store)
        try skip(0, of: id, chat, in: store)
        try skip(0, of: id, chat, in: store)
        #expect(!hasCard(chat) && chat.candidateCount == 0 && chat.agreeable.isEmpty)
        #expect(chat.talk.map(\.kind) == [.skipped] && chat.timeline.untranscribedIDs == [id])
        #expect(chat.timeline.messages.map(\.record.originalText) == ["午饭和奶茶"])
        #expect(try ledger(store).isEmpty)
        // Kept in chat.json.
        let again = loaded(try open())
        #expect(again.talk.map(\.kind) == [.skipped] && again.timeline.untranscribedIDs == [id])
    }

    @Test func aStaleSkipChangesNothing() throws {
        let store = try open()
        let id = try pending("午饭", [-950, -450], in: store)
        let chat = loaded(store)
        let session = try open(0, of: id, chat)
        try CandidateReviewStore().removeCandidate(groupID: session.groupID, expectedRevision: session.revision,
                                                   candidateID: session.draft.id, in: store)
        #expect(throws: CandidateReviewError.changed) { try chat.skipRecord(in: store) }
        chat.editorClosed(in: store)
        #expect(names(chat) == ["午饭 1"])
        // A failed save leaves everything as it was.
        let failing = CandidateReviewStore(persist: { _ in throw CocoaError(.fileWriteUnknown) })
        let group = try #require(chat.review.groups.first)
        #expect(throws: CandidateReviewError.self) {
            try failing.skipCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                      candidateID: group.snapshot.candidates[0].id, in: store)
        }
        chat.load(in: store)
        #expect(names(chat) == ["午饭 1"] && chat.timeline.untranscribedIDs.isEmpty)
    }

    // MARK: 同意

    @Test func agreeingTwiceRecordsOnce() throws {
        let store = try open()
        try pending("午饭", [-950], in: store)
        let chat = loaded(store), other = loaded(store)
        chat.agree(in: store)
        chat.agree(in: store)
        // A card that was read before, e.g. behind another window.
        other.agree(in: store)
        #expect(try ledger(store).count == 1)
        #expect(!hasCard(chat) && !hasCard(other))
    }

    @Test func aWaitingCardIsStillThereAfterARestart() throws {
        let id = try pending("午饭", [-950, -450], in: open())
        let store = try open()
        _ = try WorkflowRecovery.recover(in: store)
        let chat = loaded(store, isWatched: true)
        #expect(hasCard(chat) && chat.candidateCount == 2 && chat.review.groups.map(\.sourceID) == [id])
        #expect(!chat.reveals.isBusy, "It was there before: nothing plays.")
        #expect(try ledger(store).isEmpty)
    }

    // MARK: Appearing line by line

    @Test func onlyNewRepliesAppearAndATapShowsThem() throws {
        let store = try open()
        try pending("旧的", [-100], in: store)
        let chat = loaded(store, isWatched: true)
        #expect(!chat.reveals.isBusy)
        chat.agree(in: store)
        #expect(!chat.reveals.isBusy, "同意 changes the card in place.")
        chat.undo(in: store)
        #expect(!chat.reveals.isBusy)
        chat.agree(in: store)

        try pending("新的", [-950], minutesAgo: 1, in: store)
        chat.load(in: store)
        #expect(chat.reveals.queue == ["card"] && chat.reveals.phase("card") == .running)
        chat.load(in: store)
        #expect(chat.reveals.queue == ["card"])
        chat.reveals.finishAll()
        #expect(!chat.reveals.isBusy && chat.reveals.phase("card") == .done)
        // Read again, another entry and back: nothing plays again.
        chat.load(in: store)
        chat.reveals.watch(false)
        chat.reveals.watch(true)
        chat.load(in: store)
        #expect(!chat.reveals.isBusy)
    }

    @Test func leavingShowsEverythingAndWhatCameMeanwhileIsNotPlayed() throws {
        let store = try open()
        let chat = loaded(store, isWatched: true)
        try pending("午饭", [-950], in: store)
        chat.load(in: store)
        #expect(chat.reveals.isBusy)
        chat.reveals.watch(false)
        #expect(!chat.reveals.isBusy)
        chat.agree(in: store)
        try pending("晚饭", [-950], minutesAgo: 1, in: store)
        chat.load(in: store)
        chat.reveals.watch(true)
        #expect(!chat.reveals.isBusy && hasCard(chat))
    }

    @Test func olderNotesAndAnsweredQuestionsAreNotNew() throws {
        let store = try open()
        try StageChatTestSupport.seedNotes(60, in: store)
        let chat = loaded(store, isWatched: true)
        #expect(chat.timeline.hasOlder)
        chat.loadOlder(in: store)
        #expect(chat.timeline.messages.count == 60 && !chat.reveals.isBusy)
        // The sentence springs up; it is no reply.
        chat.recorder.input = "水果 3"
        chat.send(in: store)
        let id = try #require(chat.timeline.messages.last).id.uuidString
        #expect(chat.reveals.isArriving(id) && !chat.reveals.isBusy)
        #expect(!chat.reveals.isArriving(chat.timeline.messages[0].id.uuidString))
    }

    @Test func repliesFollowOneAnotherAndNeverBlockTheChat() {
        let reveals = ChatReveals()
        func line(_ kind: ChatTalkLine.Kind) -> ChatTimeline.Item { .talk(ChatTalkLine(kind: kind, noteIDs: [])) }
        let old = line(.noKey), first = line(.unreadable), second = line(.copied)
        reveals.watch(true)
        reveals.update([old])
        #expect(!reveals.isBusy)
        reveals.update([old, first, second, .card])
        #expect(reveals.queue == [first.id, second.id, "card"])
        #expect(reveals.phase(first.id) == .running && reveals.phase(second.id) == .waiting)
        #expect(reveals.longest(for: "card") * 3 <= ChatMotion.longestReply + 0.001)
        reveals.advance(after: first.id)
        #expect(reveals.phase(second.id) == .running && reveals.phase("card") == .waiting)
        reveals.finish(first.id)
        reveals.finish(second.id)
        #expect(reveals.phase("card") == .running)
        // Gone before its turn was over.
        reveals.update([old, first, second])
        #expect(!reveals.isBusy)
    }

    @Test func linesOverlapAndLongRepliesStayWithinTwoSeconds() {
        func plan(_ lines: Int) -> ChatRevealPlan { ChatRevealPlan(bottoms: (1...lines).map { CGFloat($0) * 24 }) }
        #expect(plan(3).gap == ChatMotion.lineGap && plan(3).duration < 0.6)
        #expect(plan(80).duration <= 2 && plan(80).gap < ChatMotion.lineGap)
        // The second line begins before the first one is finished.
        #expect(plan(3).progress(line: 0, at: 0.15) < 1 && plan(3).progress(line: 1, at: 0.15) > 0)
        #expect(plan(3).progress(line: 2, at: 0.15) == 0 && plan(3).progress(line: 2, at: 1) == 1)
        let heights = stride(from: 0, through: 0.6, by: 0.02).compactMap { plan(3).height(at: $0) }
        #expect(heights == heights.sorted() && heights.first == 0 && heights.last == 72)
        var plain = plan(80)
        plain.isPlain = true
        #expect(plain.duration == ChatMotion.plainFade && plain.height(at: 0) == nil)
    }
}
