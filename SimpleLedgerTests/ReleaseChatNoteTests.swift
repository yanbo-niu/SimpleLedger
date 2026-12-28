import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版阶段 3：长按一句话，回复、编辑、撤回、删除。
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

    private func message(_ id: UUID, _ chat: ChatController) throws -> ChatMessage {
        try #require(chat.timeline.messages.first { $0.id == id })
    }
    private func ledger(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }
    private func balance(_ id: UUID, _ store: ModelContainer) throws -> Int64 {
        try #require(try FinancialLedgerReader.load(in: store).balances[id])
    }
    private func leftovers(_ store: ModelContainer) throws -> Int {
        let context = ModelContext(store)
        return try context.fetchCount(FetchDescriptor<PendingCandidateGroup>())
            + context.fetchCount(FetchDescriptor<PendingTransactionCandidate>())
    }
    private func change(_ id: UUID, in store: ModelContainer) throws {
        let record = try #require(try ledger(store).first { $0.id == id })
        var draft = ManualTransactionDraft(transaction: record)
        draft.description = "改过的"
        #expect(try TransactionEditor().update(id: id, draft: draft, in: store))
    }

    // MARK: Recall

    @Test func recallTakesEverythingBackHoweverLongAgo() throws {
        let store = try open(), dbs = try account("DBS", "100", in: store)
        let old = Date.now.addingTimeInterval(-40 * 86_400)
        let id = try pending("鸡饭 9.5，奶茶 4.2", [Row(name: "鸡饭", amount: -950, account: dbs),
                                                Row(name: "奶茶", amount: -420, account: dbs)], at: old, in: store)
        let other = try pending("超市 20", [Row(name: "超市", amount: -2_000, account: dbs)], in: store)
        var chat = try agreed(store)
        // Long after the 10 seconds of 撤销.
        let context = ModelContext(store)
        for group in try context.fetch(FetchDescriptor<PendingCandidateGroup>()) { group.approvedAt = old }
        try context.save()
        chat = loaded(store)
        #expect(try balance(dbs, store) == 6_630 && ledger(store).count == 3)
        #expect(chat.actions(for: try message(id, chat)) == [.reply, .edit, .recall, .delete])

        chat.start(.recall, on: try message(id, chat), in: store)
        #expect(chat.noteProblem == nil && chat.errorMessage == nil)
        #expect(try balance(dbs, store) == 8_000)
        #expect(try ledger(store).map(\.transactionDescription) == ["超市"])
        let back = try message(id, chat)
        #expect(back.isUntranscribed && back.postings.isEmpty && back.record.canTranscribe)
        #expect(back.record.createdAt == old && back.record.originalText == "鸡饭 9.5，奶茶 4.2")
        #expect(chat.timeline.untranscribedIDs == [id])
        #expect(try message(other, chat).postings.count == 1)
        #expect(try leftovers(store) == 2)
        #expect(chat.actions(for: back) == [.reply, .edit, .delete])
    }

    @Test func recallRightAfterAgreeingEndsTheUndo() throws {
        let store = try open()
        let id = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], in: store)
        let chat = try agreed(store)
        #expect(chat.review.lastApproval != nil)
        chat.start(.recall, on: try message(id, chat), in: store)
        #expect(chat.review.lastApproval == nil)
        #expect(try ledger(store).isEmpty)
    }

    @Test func aRecordChangedInTheLedgerStopsRecallAndEdit() throws {
        let store = try open(), dbs = try account("DBS", "100", in: store)
        let id = try pending("鸡饭 9.5，奶茶 4.2", [Row(name: "鸡饭", amount: -950, account: dbs),
                                                Row(name: "奶茶", amount: -420, account: dbs)], in: store)
        let chat = try agreed(store)
        try change(try #require(ledger(store).first { $0.transactionDescription == "鸡饭" }).id, in: store)
        chat.load(in: store)
        for action in [ChatController.NoteAction.recall, .edit] {
            chat.start(action, on: try message(id, chat), in: store)
            #expect(chat.noteProblem?.noteID == id && chat.noteProblem?.text.contains("改过的") == true)
            #expect(chat.composing == nil)
            #expect(try ledger(store).count == 2)
            #expect(try balance(dbs, store) == 8_630)
        }
        #expect(try message(id, chat).postings.count == 2)
    }

    @Test func recordsDeletedInTheLedgerStopRecall() throws {
        let store = try open()
        let id = try pending("鸡饭 9.5，奶茶 4.2", [Row(name: "鸡饭", amount: -950), Row(name: "奶茶", amount: -420)], in: store)
        let chat = try agreed(store)
        let source = try message(id, chat).source
        #expect(try TransactionEditor().delete(id: try #require(ledger(store).first).id, in: store))
        #expect(throws: RawEntryRecallError.someDeleted(1)) { try RawEntryRecall.recall(source, in: store) }
        #expect(try ledger(store).count == 1)
        #expect(try TransactionEditor().delete(id: try #require(ledger(store).first).id, in: store))
        #expect(throws: RawEntryRecallError.allDeleted) { try RawEntryRecall.recall(source, in: store) }
        #expect(try leftovers(store) == 3)
    }

    @Test func recallNeverMakesABalanceNegative() throws {
        let store = try open(), dbs = try account("DBS", "0", in: store)
        let id = try pending("工资 100", [Row(name: "工资", amount: 10_000, account: dbs)], in: store)
        let chat = try agreed(store)
        try pending("火锅 80", [Row(name: "火锅", amount: -8_000, account: dbs)], in: store)
        chat.load(in: store)
        chat.agree(in: store)
        #expect(try balance(dbs, store) == 2_000)
        chat.start(.recall, on: try message(id, chat), in: store)
        let text = try #require(chat.noteProblem?.text)
        #expect(text.contains("DBS") && text.contains("-SGD 80.00"), "\(text)")
        #expect(try balance(dbs, store) == 2_000 && ledger(store).count == 2)

        try pending("红包 80", [Row(name: "红包", amount: 8_000, account: dbs)], in: store)
        chat.load(in: store)
        chat.agree(in: store)
        chat.start(.recall, on: try message(id, chat), in: store)
        #expect(chat.noteProblem == nil)
        #expect(try balance(dbs, store) == 0 && ledger(store).count == 2)
    }

    @Test func aForeignRecordStillWaitingForItsChargeCanBeRecalled() throws {
        let store = try open(), dbs = try account("DBS", "100", in: store)
        let id = try pending("拉面 1000 日元", [Row(name: "拉面", amount: -100_000, account: dbs, currency: "JPY")], in: store)
        let chat = try agreed(store)
        #expect(try #require(ledger(store).first).isAwaitingAmount)
        chat.start(.recall, on: try message(id, chat), in: store)
        #expect(chat.noteProblem == nil)
        #expect(try ledger(store).isEmpty && balance(dbs, store) == 10_000)
    }

    @Test func resultsNotAgreedToAreDroppedAndTheNoteIsNotDeletable() throws {
        let store = try open()
        let id = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], in: store)
        let chat = loaded(store)
        #expect(chat.actions(for: try message(id, chat)) == [.reply, .edit, .recall])
        chat.start(.recall, on: try message(id, chat), in: store)
        #expect(chat.timeline.untranscribedIDs == [id] && chat.question == nil && chat.review.groups.isEmpty)
        #expect(try leftovers(store) == 0)
    }

    @Test func aFailedSaveChangesNothing() throws {
        struct Failure: Error {}
        let store = try open(), dbs = try account("DBS", "100", in: store)
        let id = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950, account: dbs)], in: store)
        let chat = try agreed(store)
        #expect(throws: RawEntryRecallError.persistenceFailed) {
            try RawEntryRecall.recall(message(id, chat).source, replacingTextWith: "新的", in: store) { _ in throw Failure() }
        }
        chat.load(in: store)
        #expect(try message(id, chat).record.originalText == "鸡饭 9.5" && message(id, chat).postings.count == 1)
        #expect(try balance(dbs, store) == 9_050 && leftovers(store) == 2)
    }

    // MARK: Edit

    @Test func editingAPostedNoteTakesItsRecordsBackOnlyWhenSent() throws {
        let store = try open()
        let date = Date.now.addingTimeInterval(-86_400)
        let id = try pending("鸡饭 9.5", [Row(name: "鸡饭", amount: -950)], at: date, in: store)
        let chat = try agreed(store)
        chat.recorder.input = "还没写完"
        chat.start(.edit, on: try message(id, chat), in: store)
        #expect(chat.editText == "鸡饭 9.5" && !chat.canSendEdit)
        chat.stopComposing()
        #expect(try ledger(store).count == 1)

        chat.start(.edit, on: try message(id, chat), in: store)
        chat.editText = "鸡饭 10.5"
        chat.send(in: store)
        #expect(chat.composing == nil && chat.recorder.input == "还没写完")
        #expect(try ledger(store).isEmpty)
        let edited = try message(id, chat)
        #expect(edited.record.originalText == "鸡饭 10.5" && edited.record.createdAt == date && edited.isUntranscribed)
        #expect(chat.timeline.messages.count == 1)
    }

    @Test func editingAnUntranscribedNote() throws {
        let store = try open(), chat = loaded(store)
        chat.recorder.input = "鸡饭"
        chat.send(in: store)
        let note = try #require(chat.timeline.messages.first)
        chat.start(.edit, on: note, in: store)
        chat.editText = "鸡饭 5"
        chat.send(in: store)
        #expect(chat.timeline.messages.map(\.record.originalText) == ["鸡饭 5"] && chat.composing == nil)
    }

    // MARK: Delete

    @Test func deletingANoteKeepsItsRecordsInTheChat() throws {
        let store = try open()
        let id = try pending("鸡饭 9.5，奶茶 4.2", [Row(name: "鸡饭", amount: -950), Row(name: "奶茶", amount: -420)], in: store)
        var chat = try agreed(store)
        let note = try message(id, chat)
        chat.start(.delete, on: note, in: store)
        // Nothing before it is confirmed.
        #expect(chat.deletionRequest == note && chat.timeline.messages.count == 1)
        chat.delete(note, in: store)
        #expect(chat.timeline.messages.isEmpty && chat.errorMessage == nil)
        #expect(try ledger(store).count == 2)
        for _ in 0..<2 {
            let posted = chat.timeline.items().compactMap { if case .posted(_, let postings) = $0 { postings.map(\.title) } else { nil } }
            #expect(posted == [["鸡饭", "奶茶"]])
            chat = loaded(store)
        }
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
        chat.delete(first, in: store)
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
