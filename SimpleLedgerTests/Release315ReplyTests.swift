import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.15：回复和被回复的话一起转录：合成一笔，同意后都算转录过，不会重复记。
@MainActor
@Suite(.serialized)
final class Release315ReplyTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Replies-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open() throws -> ModelContainer {
        let store = try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
        var draft = AccountDraft(defaultCurrency: "SGD")
        draft.name = "现金"
        try draft.setType(.cash)
        for line in draft.lines { draft.setBalanceText("100", for: line.id) }
        _ = try AccountSaver().save(draft, in: store)
        return store
    }

    private func chat(_ store: ModelContainer) -> ChatController {
        let chat = ChatController(hasKey: { true })
        chat.load(in: store)
        return chat
    }

    @discardableResult
    private func send(_ text: String, replyingTo note: ChatMessage? = nil, _ chat: ChatController,
                      in store: ModelContainer) throws -> ChatMessage {
        if let note { chat.start(.reply, on: note, in: store) }
        chat.recorder.input = text
        chat.send(in: store)
        return try #require(chat.timeline.messages.last)
    }

    private func entry(_ id: UUID, _ store: ModelContainer) throws -> RawEntry {
        try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func prompt(_ ids: Set<UUID>, _ store: ModelContainer) -> String {
        let clipboard = ReplyClipboard()
        let other = OtherAITranscription(clipboard: clipboard,
                                         waiting: OtherAIWaiting(defaults: UserDefaults(suiteName: "Replies-\(UUID())")!))
        #expect(other.copyPrompt(noteIDs: ids, in: store))
        return clipboard.text ?? ""
    }

    private func sourceID(_ prompt: String) throws -> String {
        let notes = try #require(prompt.components(separatedBy: "\nNOTES\n").last)
        return try #require(notes.split(separator: "]").first.map { String($0.dropFirst()) })
    }

    private func answer(_ id: String, _ rows: [(String, String)]) -> String {
        ([OtherAICSVColumn.header] + rows.map {
            "\"\(id)\",\"expense\",\"\($0.1)\",\"SGD\",\"正餐\",\"现金\",\"\",\"\",\"\",\"2027-01-01\",\"\($0.0)\",\"\",\"\""
        }).joined(separator: "\n")
    }

    private func added(_ text: String, _ store: ModelContainer) throws -> OtherAIImport.Result {
        guard case .done(let result) = try OtherAIImport.run(text, in: store) else {
            Issue.record("not read")
            return .init()
        }
        return result
    }

    private func ledger(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    // MARK: The other AI

    @Test func aReplyAndItsOriginalBecomeOneRecordAndBothCountAsTranscribed() throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭花了3新币现金", chat, in: store)
        let reply = try send("鸡饭", replyingTo: first, chat, in: store)
        let other = try send("奶茶 4", chat, in: store)

        // Choosing only the reply takes the original along, and nothing else.
        let text = prompt([reply.id], store)
        #expect(text.contains("稀饭花了3新币现金\nREPLY 1 to the note, saved ") && text.contains(": 鸡饭"))
        #expect(!text.contains("奶茶 4"))

        let result = try added(answer(try sourceID(text), [("鸡饭", "3")]), store)
        #expect(result.addedRows == 1 && result.transcribedNotes == 2 && result.problems.isEmpty)
        chat.load(in: store)
        #expect(chat.timeline.pendingIDs == [first.id] && chat.timeline.untranscribedIDs == [other.id])
        #expect(chat.review.groups.count == 1)
        for message in chat.timeline.messages where message.id != other.id { #expect(chat.actions(for: message).isEmpty) }

        chat.agree(in: store)
        let posted = try ledger(store)
        #expect(posted.count == 1 && posted[0].transactionDescription == "鸡饭" && posted[0].actualAmountCents == -300)
        #expect(try entry(first.id, store).status == .succeeded && entry(reply.id, store).status == .succeeded)
        #expect(try RawEntryHistoryReader.load(in: store).filter(\.canTranscribe).map(\.id) == [other.id])

        // Undo brings both back, together.
        chat.undo(in: store)
        #expect(try ledger(store).isEmpty && chat.timeline.pendingIDs == [first.id])
        #expect(try entry(reply.id, store).status == .needsReview)
        #expect(chat.review.groups.first?.isApprovable == true)

        // 不记这笔 makes both untranscribed again.
        let group = try #require(chat.review.groups.first)
        #expect(try CandidateReviewStore().skipCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                                         candidateID: group.snapshot.candidates[0].id, in: store))
        chat.load(in: store)
        #expect(chat.timeline.untranscribedIDs == [first.id, reply.id, other.id])
    }

    @Test func aReplyThatAddsAPurchaseMayBringTwoRecords() throws {
        let store = try open(), chat = chat(store)
        let first = try send("鸡饭5块现金", chat, in: store)
        try send("还有奶茶4块", replyingTo: first, chat, in: store)
        _ = try added(answer(try sourceID(prompt([first.id], store)), [("鸡饭", "5"), ("奶茶", "4")]), store)
        chat.load(in: store)
        chat.agree(in: store)
        #expect(try ledger(store).map(\.actualAmountCents).sorted { $0! < $1! } == [-500, -400])
        #expect(chat.timeline.untranscribedIDs.isEmpty)
    }

    @Test func repliesToRepliesKeepTheirOrderAndWhatTheyAreAbout() throws {
        let store = try open(), chat = chat(store)
        let first = try send("鸡饭5块", chat, in: store)
        let second = try send("还有奶茶4块", replyingTo: first, chat, in: store)
        let third = try send("是5块", replyingTo: second, chat, in: store)
        let text = prompt([third.id], store)
        #expect(text.contains("REPLY 1 to the note") && text.contains("REPLY 2 to REPLY 1, saved "))
        let thread = try LinkedNotes.thread(of: second.id, replies: LinkedNotes.replies(in: store), in: ModelContext(store))
        #expect(thread.map(\.id) == [first.id, second.id, third.id])
    }

    @Test func aDeletedOriginalLeavesAnOrdinaryNote() throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭3块", chat, in: store)
        let reply = try send("鸡饭5块", replyingTo: first, chat, in: store)
        chat.askToDelete([first.id], in: store)
        chat.delete(try #require(chat.deletion), in: store)
        let text = prompt([reply.id], store)
        #expect(text.contains("鸡饭5块") && !text.contains("\nREPLY 1 to the note, saved"))
        #expect(try added(answer(try sourceID(text), [("鸡饭", "5")]), store).addedRows == 1)
    }

    @Test(arguments: [0, 1, 2]) func anAnswerToTheOldTextIsSkipped(_ change: Int) throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭3块", chat, in: store)
        let reply = try send("鸡饭", replyingTo: first, chat, in: store)
        let id = try sourceID(prompt([first.id], store))
        switch change {
        case 0: try send("是4块", replyingTo: first, chat, in: store)
        case 1:
            chat.start(.edit, on: reply, in: store)
            chat.editText = "面"
            chat.sendEdit(in: store)
        default:
            chat.askToDelete([reply.id], in: store)
            chat.delete(try #require(chat.deletion), in: store)
        }
        let result = try added(answer(id, [("鸡饭", "3")]), store)
        #expect(result.addedRows == 0 && result.editedNotes == 1)
        #expect(try RawEntryHistoryReader.load(in: store).allSatisfy(\.canTranscribe))
        // Nor does one without a check while the note still has a reply.
        guard change < 2 else { return }
        #expect(try added(answer(id.components(separatedBy: "-")[0], [("鸡饭", "3")]), store).addedRows == 0)
    }

    @Test func anAnswerAboutTheReplyAloneIsSkipped() throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭3块", chat, in: store)
        let reply = try send("鸡饭5块", replyingTo: first, chat, in: store)
        let id = OtherAINoteID.make(for: reply.id, text: "鸡饭5块", among: [first.id, reply.id])
        #expect(try added(answer(id, [("鸡饭", "5")]), store).editedNotes == 1)
    }

    // MARK: The app's own AI

    private func parsed(_ source: RawEntrySourceSnapshot) -> ParsedCandidateGroup {
        ParsedCandidateGroup(id: UUID(), source: source, candidates: [ParsedTransactionCandidate(
            id: UUID(), transactionDate: LedgerClock.day(of: source.createdAt), type: .personalExpense, category: .meal,
            transactionDescription: "鸡饭", actualAmountCents: -300, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: "鸡饭", ambiguities: [], currency: "SGD",
            statedCurrency: "SGD", currencyText: "新币")], ambiguities: [])
    }

    @Test func oneRequestCarriesTheWholeThread() async throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭花了3新币现金", chat, in: store)
        let reply = try send("鸡饭", replyingTo: first, chat, in: store)
        var sources: [RawEntrySourceSnapshot] = []
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in
            sources.append(source)
            return self.parsed(source)
        }, modelID: { AIProvider.saved().profile.defaultModel })
        await transcriber.transcribe(ids: [reply.id], in: store)
        #expect(transcriber.totalCount == 2 && transcriber.completedCount == 2)
        let source = try #require(sources.first)
        #expect(sources.count == 1 && source.id == first.id && source.originalText == "稀饭花了3新币现金\n鸡饭")
        let body = try ParsingContract.requestBody(provider: .openAI, source: source, accounts: [], modelID: "m")
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let input = try #require((json["input"] as? [[String: Any]])?.first?["content"] as? String)
        #expect(input.contains("\"originalText\":\"稀饭花了3新币现金\"") && input.contains("\"replies\":[{"))
        chat.load(in: store)
        #expect(chat.timeline.pendingIDs == [first.id] && chat.timeline.untranscribedIDs.isEmpty)
        chat.agree(in: store)
        #expect(try ledger(store).count == 1 && RawEntryHistoryReader.load(in: store).allSatisfy(\.hasValidCompletionReceipt))
    }

    @Test func aFailureLeavesAllOfThemToTryAgain() async throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭花了3新币现金", chat, in: store)
        let reply = try send("鸡饭", replyingTo: first, chat, in: store)
        let transcriber = RawEntryTranscriber(parse: { _, _, _ in throw ParsingError.requestFailed },
                                              modelID: { AIProvider.saved().profile.defaultModel })
        await transcriber.transcribe(ids: [first.id], in: store)
        #expect(try entry(first.id, store).status == .failed && entry(reply.id, store).status == .failed)
        chat.load(in: store)
        #expect(chat.timeline.messages.allSatisfy { chat.actions(for: $0).contains(.reply) })
    }

    @Test func fillingInByHandCoversTheReplies() throws {
        let store = try open(), chat = chat(store)
        let first = try send("稀饭3块", chat, in: store)
        let reply = try send("鸡饭", replyingTo: first, chat, in: store)
        var draft = ManualTransactionDraft()
        draft.amountText = "3"
        draft.description = "鸡饭"
        draft.category = .meal
        let source = RawEntrySourceSnapshot(try entry(first.id, store))
        _ = try #require(try ManualTransactionSaver().save(draft, source: source, in: store))
        #expect(try entry(reply.id, store).status == .succeeded)
        #expect(try RawEntryHistoryReader.load(in: store).allSatisfy(\.hasValidCompletionReceipt))
    }
}

private final class ReplyClipboard: OtherAIClipboard {
    var text: String?
    var changeCount = 0
    var hasStrings: Bool { text != nil }
    func string() -> String? { text }
    func write(_ text: String) { self.text = text; changeCount += 1 }
}
