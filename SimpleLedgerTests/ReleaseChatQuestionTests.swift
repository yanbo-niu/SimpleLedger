import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版阶段 2：缺的内容一项一项问，问答存在 chat.json 里，跟着备份和恢复走。
@MainActor
@Suite(.serialized)
final class ReleaseChatQuestionTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatQuestion-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }
    private var chatURL: URL { ChatTalkStore.url(beside: storeURL) }
    private let day = LedgerClock.today

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open() throws -> ModelContainer {
        try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
    }

    @discardableResult
    private func account(_ name: String, _ type: SGDAccountType, _ currency: String = "SGD",
                         in store: ModelContainer) throws -> UUID {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = name
        try draft.setType(type)
        for line in draft.lines { draft.setBalanceText("1000", for: line.id) }
        return try #require(try AccountSaver().save(draft, in: store))
    }

    private struct Row {
        var name = "火锅"
        var amount: Int64? = -4_800
        var type: TransactionType? = .personalExpense
        var category: TransactionCategory? = .meal
        var date: Date? = LedgerClock.today
        var account: UUID?
        var doubts: [String] = []
    }

    @discardableResult
    private func pending(_ text: String, _ rows: [Row], doubts: [String] = [], at date: Date = .now,
                         in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let source = RawEntry(originalText: text, createdAt: date, status: .needsReview)
        let candidates = rows.map { row in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: row.date, type: row.type, category: row.category,
                transactionDescription: row.name, actualAmountCents: row.amount,
                amountBasis: row.amount == nil ? .unknown : .sgd, paymentMethod: row.account == nil ? nil : .sgdAccount,
                movements: row.account.map { [ParsedAccountMovement(accountID: $0, deltaCents: row.amount)] } ?? [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: text, ambiguities: row.doubts, currency: "SGD")
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: candidates,
                                          ambiguities: doubts)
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

    private func type(_ text: String, _ chat: ChatController, in store: ModelContainer) {
        chat.recorder.input = text
        chat.send(in: store)
    }

    private func choose(_ answer: ChatQuestion.Answer, _ chat: ChatController, in store: ModelContainer) throws {
        let question = try #require(chat.question)
        chat.choose(try #require(question.options.first { $0.answer == answer }), for: question, in: store)
        #expect(chat.review.errorMessage == nil)
    }

    private func candidates(_ chat: ChatController) -> [ParsedTransactionCandidate] {
        chat.review.groups.flatMap(\.snapshot.candidates)
    }
    private func ledger(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }
    private func hasCard(_ chat: ChatController) -> Bool { chat.timeline.items().contains(.card) }
    private var dayText: String { CandidatePresentation.dayText(day) }

    // MARK: Asking

    @Test func oneThingAtATimeThenTheCardAndNothingIsPostedBefore() throws {
        let store = try open()
        let cash = try account("现金", .cash, in: store)
        let dbs = try account("DBS 储蓄卡", .bank, in: store)
        try pending("火锅 DBS，水果 6.8", [Row(amount: nil, account: dbs), Row(name: "水果", amount: -680, category: .groceries)],
                    in: store)
        let chat = loaded(store)
        #expect(chat.question?.text == "\(dayText)的火锅花了多少？" && chat.question?.amountCurrency == "SGD")
        #expect(!hasCard(chat) && chat.timeline.items().last == chat.question.map(ChatTimeline.Item.question))

        // Not usable: said so, nothing saved, still waiting.
        for text in ["0", "9.555", "-5"] {
            type(text, chat, in: store)
            #expect(chat.questionHint != nil && chat.recorder.input == text && chat.timeline.messages.count == 1)
        }
        // Anything else is a new note, and the question stays last.
        type("奶茶 4.5", chat, in: store)
        #expect(chat.timeline.messages.count == 2 && chat.question?.key.topic == .amount)
        #expect(chat.timeline.items().last == chat.question.map(ChatTimeline.Item.question))

        type("48块", chat, in: store)
        #expect(chat.timeline.messages.count == 2 && chat.recorder.input.isEmpty && chat.questionHint == nil)
        #expect(candidates(chat)[0].actualAmountCents == -4_800 && candidates(chat)[0].movements.map(\.deltaCents) == [-4_800])
        #expect(chat.question?.text == "\(dayText)的水果，用什么付的？")
        #expect(chat.question?.options.map(\.title) == ["DBS 储蓄卡", "现金", "未指定"])
        type("现金", chat, in: store)
        #expect(chat.question == nil && hasCard(chat) && chat.timeline.messages.count == 2)
        #expect(candidates(chat)[1].movements.map(\.accountID) == [cash])
        #expect(chat.talk.map(\.kind) == [
            .question("\(dayText)的火锅花了多少？", detail: nil), .reply("48块"),
            .question("\(dayText)的水果，用什么付的？", detail: nil), .reply("现金")])
        #expect(try ledger(store).isEmpty)
        chat.agree(in: store)
        #expect(try ledger(store).count == 2)
        // 已记 comes after the last answer.
        let items = chat.timeline.items()
        #expect(items.last.map { if case .posted(_, let postings) = $0 { postings.count } else { 0 } } == 2)
    }

    @Test func unspecifiedIsAcceptedOnceAlsoAfterReopeningAndUndo() throws {
        let store = try open()
        try account("DBS", .bank, in: store)
        try pending("火锅 48", [Row()], in: store)
        let chat = loaded(store)
        try choose(.unspecified, chat, in: store)
        #expect(chat.question == nil && hasCard(chat))
        let again = loaded(store)
        #expect(again.question == nil && hasCard(again))
        #expect(again.talk.map(\.kind) == [.question("\(dayText)的火锅，用什么付的？", detail: nil), .reply("未指定")])
        again.agree(in: store)
        #expect(try ledger(store).first?.readFinancials().movements.isEmpty == true)
        again.undo(in: store)
        #expect(again.question == nil && hasCard(again))
    }

    @Test func withoutAccountsNothingIsAskedAboutThem() throws {
        let store = try open()
        try pending("火锅 48", [Row()], in: store)
        #expect(loaded(store).question == nil)
    }

    @Test func everyDoubtIsAskedOnItsOwn() throws {
        let store = try open()
        let dbs = try account("DBS", .bank, in: store)
        try pending("朋友给了 20", [Row(name: "朋友给的", amount: -2_000, account: dbs,
                                     doubts: [CandidateIssueText.directionGuessed, CandidateIssueText.currencyAmbiguous,
                                              "不确定是一次还是两次。"])],
                    doubts: ["这句话可能还有别的账。"], in: store)
        let chat = loaded(store)
        #expect(chat.question?.key.topic == .groupDoubt && chat.question?.detail == "这句话可能还有别的账。")
        try choose(.fine, chat, in: store)
        #expect(chat.question?.text == "\(dayText)的朋友给的是支出还是收入？")
        try choose(.income, chat, in: store)
        #expect(candidates(chat)[0].type == .personalIncome && candidates(chat)[0].actualAmountCents == 2_000)
        #expect(candidates(chat)[0].movements.map(\.deltaCents) == [2_000])
        #expect(chat.question?.key.topic == .currency)
        try choose(.currency("SGD"), chat, in: store)
        // 正餐 is not a kind of income.
        #expect(chat.question?.key.topic == .category)
        #expect(chat.question?.options.count == TransactionCategory.incomeCategories.count)
        try choose(.category(try #require(TransactionCategory.incomeCategories.first)), chat, in: store)
        #expect(chat.question?.detail == "不确定是一次还是两次。")
        try choose(.fine, chat, in: store)
        #expect(chat.question == nil && chat.agreeable.count == 1)
        chat.agree(in: store)
        #expect(try ledger(store).first?.actualAmountCents == 2_000)
    }

    @Test func anotherCurrencyDateAndRemovingARecord() throws {
        let store = try open()
        let dbs = try account("DBS", .bank, in: store)
        try pending("拉面 900", [Row(name: "拉面", amount: -90_000, date: nil, account: dbs,
                                    doubts: [CandidateIssueText.currencyAmbiguous]),
                                Row(name: "取现", amount: -10_000, account: dbs,
                                    doubts: [CandidateIssueText.recordTransferManually])], in: store)
        let chat = loaded(store)
        try choose(.currency("JPY"), chat, in: store)
        // The card has no JPY: its own change waits for the actual charge.
        #expect(candidates(chat)[0].currency == "JPY" && candidates(chat)[0].secondCurrency == "SGD")
        #expect(candidates(chat)[0].movements.map(\.deltaCents) == [nil])
        #expect(chat.question?.text == "拉面是哪一天的？")
        try choose(.date(day), chat, in: store)
        #expect(chat.question?.options.map(\.answer) == [.remove, .edit])
        type("删掉这一笔", chat, in: store)
        #expect(candidates(chat).count == 2, "Removing needs the button and its confirmation.")
        let asked = try #require(chat.question), remove = try #require(asked.options.first { $0.answer == .remove })
        chat.askToRemove(remove, for: asked)
        #expect(chat.isConfirmingRemoval && candidates(chat).count == 2)
        chat.remove(try #require(chat.removal), in: store)
        #expect(chat.question == nil && candidates(chat).map(\.transactionDescription) == ["拉面"])
        // Confirmed again, the same alert cannot reach another record.
        chat.remove(try #require(chat.removal), in: store)
        #expect(candidates(chat).count == 1)
        chat.agree(in: store)
        #expect(try ledger(store).first?.isAwaitingAmount == true)
    }

    @Test func theEditorAnswersAQuestionToo() throws {
        let store = try open()
        try account("DBS", .bank, in: store)
        try pending("火锅", [Row(amount: nil)], in: store)
        let chat = loaded(store)
        try choose(.edit, chat, in: store)
        let session = try #require(chat.review.editingSession)
        // Closed without saving: still asked.
        chat.editorClosed(in: store)
        #expect(chat.question?.key.topic == .amount && chat.talk.isEmpty)
        try choose(.edit, chat, in: store)
        var draft = session.draft
        draft.actualAmountText = "-48"
        try CandidateReviewStore().saveCandidate(groupID: session.groupID, expectedRevision: session.revision, draft: draft, in: store)
        chat.editorClosed(in: store)
        // 未指定 was left on purpose in the editor.
        #expect(chat.question == nil && hasCard(chat))
        #expect(chat.talk.map(\.kind).last == .reply("自己改好了"))
    }

    @Test func theQuestionOnScreenStaysWhenOtherResultsArrive() throws {
        let store = try open()
        try pending("火锅", [Row(amount: nil)], in: store)
        let chat = loaded(store)
        let key = try #require(chat.question?.key)
        try pending("更早的火锅", [Row(name: "早饭", amount: nil)], at: .now.addingTimeInterval(-60), in: store)
        chat.load(in: store)
        #expect(chat.question?.key == key)
        type("48", chat, in: store)
        #expect(chat.question?.text.contains("早饭") == true)
        // Transcribing more is asked below the question.
        type("奶茶 4.5", chat, in: store)
        chat.askHowToTranscribe()
        let items = chat.timeline.items()
        #expect(items.dropLast().last == chat.question.map(ChatTimeline.Item.question))
    }

    @Test func typedAnswers() {
        func amount(_ text: String, _ currency: String = "SGD") -> ChatQuestions.Typed {
            ChatQuestions.read(text, for: ChatQuestion(key: .init(sourceID: UUID(), candidateID: UUID(), topic: .amount),
                                                       text: "", amountCurrency: currency))
        }
        #expect(amount(" ４8。5 ") == .amount(4_850) && amount("SGD 48") == .amount(4_800) && amount("48 新币") == .amount(4_800))
        #expect(amount("900円", "JPY") == .amount(90_000))
        #expect(amount("3,200") == .unclear && amount("0.00") == .unclear)
        #expect(amount("奶茶 4") == .newNote && amount("48 人民币") == .newNote && amount("块") == .newNote)
        let options = ["DBS 储蓄卡", "DBS 信用卡", "OCBC 卡"].map { ChatQuestion.Option(answer: .account(UUID()), title: $0) }
        let question = ChatQuestion(key: .init(sourceID: UUID(), candidateID: UUID(), topic: .account), text: "", options: options)
        #expect(ChatQuestions.read("ocbc", for: question) == .option(options[2]))
        #expect(ChatQuestions.read("DBS", for: question) == .newNote)
        #expect(ChatQuestions.read("DBS 信用卡", for: question) == .option(options[1]))
        #expect(ChatQuestions.read("OCBC 卡 午饭 5", for: question) == .newNote)
    }

    // MARK: Keeping

    @Test func everyKindOfLineSurvivesTheFile() throws {
        let ids: Set<UUID> = [UUID(), UUID()]
        let kinds: [ChatTalkLine.Kind] = [.ask, .chosen(.api), .chosen(.otherAI), .chosen(.later), .noKey, .copied, .answer,
                                          .pasted("好的"), .unreadable, .stillPrompt, .problems(title: "a", details: ["b", "c"]),
                                          .question("q", detail: nil), .question("q", detail: "d"), .reply("48"),
                                          .recorded([UUID()])]
        let content = ChatTalkContent(lines: kinds.map { ChatTalkLine(kind: $0, noteIDs: ids) }, unspecified: [UUID()])
        #expect(ChatTalkStore.decode(try #require(ChatTalkStore.encode(content))) == content)
    }

    @Test func aDamagedOrNewerFileNeverAffectsTheRecords() throws {
        let store = try open()
        try pending("火锅 48", [Row()], in: store)
        #expect(ChatTalkStore.write(Data("{broken".utf8), to: chatURL))
        let chat = loaded(store)
        #expect(chat.talk.isEmpty && chat.timeline.messages.count == 1 && hasCard(chat) && !chat.loadFailed)
        let aside = chatURL.deletingLastPathComponent().appendingPathComponent("chat-damaged.json")
        #expect(try Data(contentsOf: aside) == Data("{broken".utf8))
        // Written by a newer version: left alone.
        let newer = Data(#"{"version":2,"future":true}"#.utf8)
        #expect(ChatTalkStore.write(newer, to: chatURL))
        let other = loaded(store)
        other.askHowToTranscribe()
        type("奶茶 4.5", other, in: store)
        other.askHowToTranscribe()
        other.choose(.later, for: try #require(other.talk.last), in: store)
        #expect(try Data(contentsOf: chatURL) == newer)
    }

    @Test func recordsMadeInTheChatFollowTheLedger() throws {
        let store = try open()
        let chat = loaded(store)
        var draft = ManualTransactionDraft()
        draft.amountText = "5.20"
        draft.description = "奶茶"
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        chat.recorded(id, in: store)
        func posted(_ chat: ChatController) -> [ChatPosting] {
            chat.timeline.items().flatMap { if case .posted(_, let postings) = $0 { postings } else { [ChatPosting]() } }
        }
        #expect(posted(chat).map(\.number) == ["5.20"])
        let context = ModelContext(store)
        let record = try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        record.transactionDescription = "咖啡"
        try context.save()
        #expect(posted(loaded(store)).map(\.title) == ["咖啡"])
        context.delete(record)
        try context.save()
        #expect(posted(loaded(store)).isEmpty)
    }

    @Test func linesAboutDeletedNotesGoAndAnOpenPanelIsNotKept() throws {
        let store = try open()
        try pending("火锅", [Row(amount: nil)], in: store)
        let chat = loaded(store)
        type("48", chat, in: store)
        type("奶茶 4.5", chat, in: store)
        chat.askHowToTranscribe()
        #expect(loaded(store).talk.map(\.kind).contains(.ask) == false)
        chat.choose(.later, for: try #require(chat.talk.last), in: store)
        #expect(loaded(store).talk.count == 4)
        let context = ModelContext(store)
        try context.fetch(FetchDescriptor<RawEntry>()).filter { $0.originalText == "奶茶 4.5" }.forEach(context.delete)
        try context.save()
        #expect(loaded(store).talk.map(\.kind) == [.question("\(dayText)的火锅花了多少？", detail: nil), .reply("48")])
        #expect(ChatTalkStore(url: chatURL).load()?.lines.count == 2)
    }

    /// Thousands of lines: older ones wait for their notes, and it stays quick.
    @Test func manyLinesWaitForTheirNotes() throws {
        let store = try open()
        let context = ModelContext(store)
        var lines: [ChatTalkLine] = []
        for index in 0..<3_000 {
            let date = Date.now.addingTimeInterval(Double(index - 3_000) * 3_600)
            let entry = RawEntry(originalText: "n\(index)", createdAt: date)
            context.insert(entry)
            lines.append(ChatTalkLine(kind: .question("q\(index)", detail: nil), noteIDs: [entry.id], date: date.addingTimeInterval(1)))
            lines.append(ChatTalkLine(kind: .reply("a\(index)"), noteIDs: [entry.id], date: date.addingTimeInterval(2)))
        }
        try context.save()
        #expect(ChatTalkStore(url: chatURL).save(ChatTalkContent(lines: lines)))
        let chat = loaded(store)
        func shown() -> Int { chat.timeline.items().count { if case .talk = $0 { true } else { false } } }
        #expect(shown() == 2 * ChatTimelineReader.pageSize)
        let start = ContinuousClock.now
        chat.loadOlder(in: store)
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(shown() == 4 * ChatTimelineReader.pageSize)
    }

    // MARK: Backup

    /// One answered question in the store and its file; the backup of both.
    private func answeredBackup() throws -> Data {
        try autoreleasepool {
            let store = try open()
            try pending("火锅", [Row(amount: nil)], in: store)
            type("48", loaded(store), in: store)
            return try StoreBackupMaker.make(from: store, summariesURL: folder.appendingPathComponent("s.json"))
        }
    }

    private func restore(_ backup: Data, tamper: ((inout StoreInventory) -> Void)? = nil) throws {
        try autoreleasepool { try StoreRestore.stage(StoreRestore.check(backup), for: open()) }
        try StoreRestore.applyPending(to: storeURL, summariesURL: folder.appendingPathComponent("s.json"), tamper: tamper)
        StoreRestore.lastOutcome = nil
    }

    @Test func theTalkTravelsWithTheBackup() throws {
        let backup = try answeredBackup()
        let wanted = try Data(contentsOf: chatURL)
        // Said after the backup.
        try autoreleasepool {
            let store = try open()
            try pending("晚饭", [Row(name: "晚饭", amount: nil)], in: store)
            type("12", loaded(store), in: store)
        }
        let later = try Data(contentsOf: chatURL)
        #expect(later != wanted)
        // A restore that fails its check keeps the talk as it is.
        try restore(backup) { $0.counts["RawEntry"] = 99 }
        #expect(try Data(contentsOf: chatURL) == later)

        try restore(backup)
        #expect(try Data(contentsOf: chatURL) == wanted)
        try autoreleasepool {
            let chat = loaded(try open())
            #expect(chat.talk.map(\.kind) == [.question("\(dayText)的火锅花了多少？", detail: nil), .reply("48")])
        }
        // What was replaced is kept beside the copy of the previous records.
        let snapshots = folder.appendingPathComponent(StoreSnapshot.folderName)
        let kept = try FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)
            .compactMap { try? Data(contentsOf: $0.appendingPathComponent("chat.json")) }
        #expect(kept.contains(later))
    }

    /// A backup of 3.10 or earlier has no talk: the records come back alone.
    @Test func anOlderBackupWithoutTalkStillRestores() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: answeredBackup()) as? [String: Any])
        #expect(json["chat"] != nil && json["version"] as? Int == 1)
        json["chat"] = nil
        let older = try JSONSerialization.data(withJSONObject: json)
        try restore(older)
        #expect(!FileManager.default.fileExists(atPath: chatURL.path))
        try autoreleasepool {
            let chat = loaded(try open())
            #expect(chat.talk.isEmpty && chat.timeline.messages.count == 1 && hasCard(chat))
        }
    }
}
