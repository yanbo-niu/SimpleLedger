import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版阶段 3：长按一句话：转录前能回复、编辑、多选、删除，转录后只能回复。
@MainActor
@Suite(.serialized)
final class ReleaseChatNoteTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatNote-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }
    private var chatURL: URL { ChatTalkStore.url(beside: storeURL) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open() throws -> ModelContainer {
        try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
    }

    private func account(_ name: String, _ balance: String, in store: ModelContainer) throws -> UUID {
        var draft = AccountDraft(defaultCurrency: "SGD")
        draft.name = name
        try draft.setType(.bank)
        for line in draft.lines { draft.setBalanceText(balance, for: line.id) }
        return try #require(try AccountSaver().save(draft, in: store))
    }

    private struct Row {
        var name: String
        var amount: Int64
        var account: UUID?
        var currency = "SGD"
        /// The account side; nil with another currency: still to be filled in.
        var movement: Int64?
    }

    @discardableResult
    private func pending(_ text: String, _ rows: [Row], at date: Date = .now, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let source = RawEntry(originalText: text, createdAt: date, status: .needsReview)
        let candidates = rows.map { row in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: LedgerClock.day(of: date),
                type: row.amount < 0 ? .personalExpense : .personalIncome,
                category: row.amount < 0 ? .meal : .partTimeIncome,
                transactionDescription: row.name, actualAmountCents: row.amount,
                amountBasis: .sgd, paymentMethod: row.account == nil ? nil : .sgdAccount,
                movements: row.account.map {
                    [ParsedAccountMovement(accountID: $0, deltaCents: row.currency == "SGD" ? row.amount : row.movement)]
                } ?? [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: text, ambiguities: [], currency: row.currency,
                secondCurrency: row.currency == "SGD" ? nil : "SGD")
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (index, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return source.id
    }

    private func loaded(_ store: ModelContainer) -> ChatController {
        let chat = ChatController(hasKey: { true })
        chat.load(in: store)
        return chat
    }

    private func agreed(_ store: ModelContainer) throws -> ChatController {
        let chat = loaded(store)
        chat.agree(in: store)
        #expect(chat.review.errorMessage == nil && chat.review.groups.isEmpty, "\(chat.review.failures) \(chat.question?.text ?? "") \(chat.review.groups.map(\.blockReason))")
        return chat
    }

    private func send(_ text: String, _ chat: ChatController, in store: ModelContainer) throws -> ChatMessage {
        chat.recorder.input = text
        chat.send(in: store)
        return try #require(chat.timeline.messages.last)
    }
    private func texts(_ chat: ChatController) -> [String] { chat.timeline.messages.map(\.record.originalText) }
    private func ledger(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    // MARK: Before and after transcribing

    @Test func onlyAnUntranscribedNoteCanBeEditedOrDeleted() throws {
        let store = try open(), chat = loaded(store)
        let note = try send("超市 20", chat, in: store)
        #expect(chat.actions(for: note) == [.reply, .edit, .select, .delete])
        let id = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], in: store)
        chat.load(in: store)
        #expect(chat.actions(for: try #require(chat.timeline.messages.first { $0.id == id })) == [.reply])
        chat.agree(in: store)
        let posted = try #require(chat.timeline.messages.first { $0.id == id })
        #expect(posted.postings.count == 1 && chat.actions(for: posted) == [.reply])
        chat.askToDelete([posted.id], in: store)
        #expect(!chat.isConfirmingDeletion && chat.errorMessage != nil && chat.timeline.messages.count == 2)
        #expect(try ledger(store).count == 1)
    }

    @Test(arguments: [RawEntryStatus.processing, .failed]) func whileTranscribingAndAfterAFailure(_ status: RawEntryStatus) throws {
        let store = try open(), context = ModelContext(store)
        context.insert(RawEntry(originalText: "鸡饭 9.5", status: status))
        try context.save()
        let chat = loaded(store)
        #expect(chat.actions(for: try #require(chat.timeline.messages.first)) == (status == .failed ? [.reply, .edit, .select, .delete] : [.reply]))
    }

    // MARK: Delete

    @Test func aDeletedNoteLeavesTheChatAfterConfirming() throws {
        let store = try open()
        var chat = loaded(store)
        let note = try send("鸡饭 9.5", chat, in: store)
        _ = try send("奶茶 4", chat, in: store)
        chat.askHowToTranscribe()
        chat.start(.delete, on: note, in: store)
        #expect(chat.isConfirmingDeletion && chat.deletion?.records.map(\.id) == [note.id] && chat.timeline.messages.count == 2)
        chat.delete(try #require(chat.deletion), in: store)
        #expect(texts(chat) == ["奶茶 4"] && !chat.isConfirmingDeletion && chat.errorMessage == nil)
        // 「这 N 条怎么转录？」 counts only what is left.
        #expect(chat.isAsking && chat.talk.last?.noteIDs == chat.timeline.untranscribedIDs)
        chat = loaded(store)
        #expect(texts(chat) == ["奶茶 4"])
    }

    @Test func aNoteTranscribedMeanwhileIsNotDeletedOrEdited() throws {
        let store = try open(), chat = loaded(store)
        let note = try send("鸡饭 9.5", chat, in: store)
        chat.askToDelete([note.id], in: store)
        chat.start(.edit, on: note, in: store)
        chat.editText = "鸡饭 10"
        let context = ModelContext(store)
        for entry in try context.fetch(FetchDescriptor<RawEntry>()) { entry.status = .processing }
        try context.save()
        chat.send(in: store)
        #expect(chat.errorMessage != nil && chat.editText == "鸡饭 10")
        chat.errorMessage = nil
        chat.delete(try #require(chat.deletion), in: store)
        #expect(chat.errorMessage?.contains("没有删除") == true)
        chat.load(in: store)
        #expect(texts(chat) == ["鸡饭 9.5"] && chat.composing == nil)
    }

    // MARK: Several at once

    @Test func aLongPressStartsWithThatSentenceTicked() throws {
        let store = try open(), chat = loaded(store)
        let first = try send("鸡饭 9.5", chat, in: store)
        _ = try send("奶茶 4", chat, in: store)
        chat.askHowToTranscribe()
        chat.start(.select, on: first, in: store)
        #expect(chat.selection == [first.id] && !chat.isAsking)
        chat.selection = nil
        chat.startSelecting()
        #expect(chat.selection == [])
    }

    @Test func severalAreDeletedTogetherAndCancellingKeepsThemTicked() throws {
        let store = try open(), chat = loaded(store)
        let first = try send("鸡饭 9.5", chat, in: store), second = try send("奶茶 4", chat, in: store)
        chat.start(.reply, on: second, in: store)
        let reply = try send("在学校", chat, in: store)
        chat.start(.select, on: first, in: store)
        chat.toggle(second.id)
        chat.askToDeleteSelected(in: store)
        #expect(chat.deletion?.request.count == 2)
        // 取消
        chat.isConfirmingDeletion = false
        #expect(chat.selection == [first.id, second.id] && chat.timeline.messages.count == 3)
        chat.askToDeleteSelected(in: store)
        chat.delete(try #require(chat.deletion), in: store)
        #expect(chat.selection == nil && texts(chat) == ["在学校"] && chat.errorMessage == nil)
        #expect(chat.quote(for: reply.id) == ChatQuote(noteID: second.id, text: nil))
        #expect(!String(decoding: try Data(contentsOf: chatURL), as: UTF8.self).contains("奶茶"))
    }

    enum Change: CaseIterable { case transcribing, edited, gone }

    @Test(arguments: Change.allCases) func oneChangedSentenceKeepsThemAll(_ change: Change) throws {
        let store = try open(), chat = loaded(store)
        let first = try send("鸡饭 9.5", chat, in: store)
        _ = try send("奶茶 4", chat, in: store)
        chat.startSelecting()
        chat.selectAll()
        chat.askToDeleteSelected(in: store)
        let context = ModelContext(store), id = first.id
        let entry = try #require(try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id })).first)
        switch change {
        case .transcribing: entry.status = .processing
        case .edited: try RawEntryTextEditor.save("鸡饭 10", for: RawEntrySourceSnapshot(entry), in: store)
        case .gone: context.delete(entry)
        }
        try context.save()
        chat.delete(try #require(chat.deletion), in: store)
        #expect(chat.errorMessage?.contains("一条都没有删除") == true)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == (change == .gone ? 1 : 2))
        chat.load(in: store)
        #expect(chat.selection == chat.timeline.untranscribedIDs)
    }

    @Test func transcribedSentencesCannotBeTickedOrDeleted() throws {
        let store = try open(), chat = loaded(store)
        let note = try send("超市 20", chat, in: store)
        let done = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], in: store)
        chat.load(in: store)
        chat.startSelecting(with: done)
        #expect(chat.selection == [])
        chat.toggle(done)
        #expect(chat.selection == [])
        chat.selectAll()
        #expect(chat.selection == [note.id])
        chat.askToDelete([note.id, done], in: store)
        #expect(!chat.isConfirmingDeletion && chat.errorMessage != nil)
        #expect(chat.timeline.messages.count == 2)
    }

    // MARK: Edit

    @Test func editingKeepsTheTimeAndWhatWasBeingTyped() throws {
        let store = try open(), chat = loaded(store)
        let note = try send("鸡饭", chat, in: store)
        chat.recorder.input = "还没写完"
        chat.start(.edit, on: note, in: store)
        #expect(chat.editText == "鸡饭" && !chat.canSendEdit)
        chat.stopComposing()
        chat.start(.edit, on: note, in: store)
        chat.editText = "鸡饭 5"
        chat.send(in: store)
        #expect(texts(chat) == ["鸡饭 5"] && chat.composing == nil && chat.recorder.input == "还没写完")
        #expect(chat.timeline.messages.first?.record.createdAt == note.record.createdAt)
    }

    // MARK: Reply

    @Test func aReplyKeepsTheSentenceItIsAbout() throws {
        let store = try open()
        var chat = loaded(store)
        chat.recorder.input = "鸡饭 9.5"
        chat.send(in: store)
        let first = try #require(chat.timeline.messages.first)
        chat.start(.reply, on: first, in: store)
        chat.recorder.input = "还有奶茶 4"
        chat.send(in: store)
        let reply = try #require(chat.timeline.messages.last)
        #expect(chat.composing == nil && chat.timeline.messages.count == 2)
        #expect(reply.record.originalText == "还有奶茶 4")
        chat = loaded(store)
        #expect(chat.quote(for: reply.id) == ChatQuote(noteID: first.id, text: "鸡饭 9.5"))
        chat.askToDelete([first.id], in: store)
        chat.delete(try #require(chat.deletion), in: store)
        #expect(chat.quote(for: reply.id) == ChatQuote(noteID: first.id, text: nil))
        #expect(!String(decoding: try Data(contentsOf: chatURL), as: UTF8.self).contains("鸡饭"))
    }

    @Test func aFileFromStageTwoIsStillRead() throws {
        let note = UUID()
        let old = #"{"version":1,"lines":[{"id":"\#(UUID())","kind":"reply","date":0,"notes":["\#(note)"],"text":"48"}],"unspecified":[]}"#
        let content = try #require(ChatTalkStore.decode(Data(old.utf8)))
        #expect(content.lines.map(\.kind) == [.reply("48")] && content.quotes.isEmpty)
    }

    @Test func aReplyToTheQuestionIsNeverANewNote() throws {
        let store = try open()
        _ = try account("DBS", "100", in: store)
        try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], in: store)
        let chat = loaded(store)
        chat.reply(to: try #require(chat.question))
        chat.recorder.input = "随便"
        chat.send(in: store)
        #expect(chat.questionHint != nil && chat.timeline.messages.count == 1 && chat.composing != nil)
        chat.recorder.input = "DBS"
        chat.send(in: store)
        #expect(chat.question == nil && chat.composing == nil && chat.recorder.input.isEmpty)
        #expect(chat.timeline.messages.count == 1)
    }
}
