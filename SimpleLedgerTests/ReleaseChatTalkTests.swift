import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版「这 N 条怎么转录？」：三个选项、复制提示词、贴回答案、读不出来、改过的原话。
@MainActor
struct ReleaseChatTalkTests {
    @MainActor
    private final class Board: OtherAIClipboard {
        var text: String?
        var changeCount = 0
        var hasStrings: Bool { text != nil }
        func string() -> String? { text }
        func write(_ text: String) { self.text = text; changeCount += 1 }
    }

    private let store: ModelContainer
    private let board = Board()
    private let flow: OtherAITranscription
    private let chat: ChatController

    init() throws {
        store = try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                                   cloudKitDatabase: .none))
        let defaults = try #require(UserDefaults(suiteName: "chat-talk-\(UUID())"))
        flow = OtherAITranscription(clipboard: board, waiting: OtherAIWaiting(defaults: defaults))
        chat = ChatController(otherAI: flow, hasKey: { false })
    }

    private func note(_ text: String) throws -> UUID {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text)
        context.insert(entry)
        try context.save()
        return entry.id
    }

    private var open: ChatTalkLine? { chat.talk.last { $0.id == chat.openLineID } }
    private var kinds: [ChatTalkLine.Kind] { chat.talk.map(\.kind) }

    private func choose(_ way: ChatTalkLine.Way) throws {
        chat.askHowToTranscribe()
        chat.choose(way, for: try #require(open), in: store)
    }

    /// The ids as the copied prompt gives them, in the order of the notes.
    private func codes() throws -> [String] {
        try #require(board.text).matches(of: /\[(N[0-9A-F-]+)\] saved/).map { String($0.output.1) }
    }

    private func csv(_ rows: [(String, String, String)]) -> String {
        "source_id,type,amount,content\n" + rows.map { "\($0.0),expense,\($0.1),\($0.2)" }.joined(separator: "\n")
    }

    private func pendingCount() throws -> Int {
        try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>())
    }

    @Test func askingAloneDoesNothingAndLaterKeepsTheButton() throws {
        let id = try note("鸡饭 5")
        chat.load(in: store)
        chat.askHowToTranscribe()
        chat.askHowToTranscribe()
        #expect(kinds == [.ask] && chat.isAsking)
        #expect(open?.noteIDs == [id])
        #expect(board.text == nil)
        chat.choose(.later, for: try #require(open), in: store)
        #expect(kinds == [.ask, .chosen(.later)] && !chat.isAsking && chat.openLineID == nil)
        #expect(chat.timeline.untranscribedIDs == [id] && board.text == nil)
    }

    @Test func withoutAKeyTheReasonIsGivenAndNothingFails() throws {
        let id = try note("鸡饭 5")
        chat.load(in: store)
        try choose(.api)
        #expect(open?.kind == .noKey)
        #expect(!chat.isTranscribing && chat.timeline.untranscribedIDs == [id])
        #expect(chat.timeline.messages.first?.failure == nil)
        #expect(!chat.isWaitingForAnswer)
    }

    @Test func aPastedAnswerBecomesTheCardAndNothingIsPosted() throws {
        _ = try note("鸡饭 5")
        _ = try note("奶茶 4.2")
        chat.load(in: store)
        try choose(.otherAI)
        #expect(open?.kind == .copied && chat.isWaitingForAnswer && flow.waiting.isWaiting())
        let codes = try codes()
        #expect(codes.count == 2)
        // A note written meanwhile is an ordinary note.
        chat.recorder.input = "水果 6.8"
        chat.send(in: store)
        #expect(chat.timeline.messages.count == 3 && chat.isWaitingForAnswer)

        chat.recorder.input = "Here you go:\n" + csv([(codes[0], "5", "鸡饭"), (codes[1], "4.2", "奶茶")])
        chat.send(in: store)
        #expect(chat.recorder.input.isEmpty)
        #expect(chat.timeline.messages.count == 3, "The table is not kept as a note.")
        #expect(kinds.last == .answer && chat.talk.last?.noteIDs.count == 2)
        #expect(chat.openLineID == nil && !flow.waiting.isWaiting())
        #expect(chat.candidateCount == 2 && chat.timeline.untranscribedIDs.count == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)

        // The card, then 已记, right under the answer.
        func after() -> ChatTimeline.Item? {
            let items = chat.timeline.items()
            let index = items.firstIndex { if case .talk(let line) = $0 { line.kind == .answer } else { false } }
            return index.flatMap { $0 + 1 < items.count ? items[$0 + 1] : nil }
        }
        #expect(after() == .card)
        chat.agree(in: store)
        if case .posted(_, let postings) = after() { #expect(postings.count == 2) } else { Issue.record("no 已记") }
    }

    @Test func whatCannotBeReadChangesNothing() throws {
        let id = try note("鸡饭 5")
        chat.load(in: store)
        try choose(.otherAI)
        let prompt = try #require(board.text)
        chat.receive("好的，这是你要的账目整理，请问还需要什么吗？我可以继续帮你。", in: store)
        #expect(kinds.suffix(2).last == .unreadable)
        if case .pasted(let start) = kinds.suffix(2).first { #expect(start.count == 25) } else { Issue.record("no bubble") }
        // Forgot to copy the answer: the prompt is never shown nor saved.
        chat.recorder.input = prompt
        chat.send(in: store)
        #expect(open?.kind == .stillPrompt && chat.timeline.messages.count == 1)
        // The answer can still be pasted.
        chat.receive(csv([(try codes()[0], "5", "鸡饭")]), in: store)
        #expect(chat.timeline.pendingIDs == [id] && chat.candidateCount == 1)
    }

    @Test func aNoteEditedAfterCopyingIsSkippedAndCanBeCopiedAgain() throws {
        let id = try note("鸡饭 5")
        _ = try note("奶茶 4.2")
        chat.load(in: store)
        try choose(.otherAI)
        let old = try codes()
        let context = ModelContext(store)
        let entry = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
        try RawEntryTextEditor.save("鸡饭 6", for: RawEntrySourceSnapshot(entry), in: store)

        chat.receive(csv([(old[0], "5", "鸡饭"), (old[1], "4.2", "奶茶")]), in: store)
        #expect(chat.candidateCount == 1 && chat.timeline.untranscribedIDs == [id])
        guard case .problems(_, let details) = open?.kind else { Issue.record("no reason"); return }
        #expect(details.contains { $0.contains("第 1 行（鸡饭 6）") })
        #expect(open?.noteIDs == [id] && flow.waiting.isWaiting())
        chat.copyAgain(for: try #require(open), in: store)
        let new = try codes()
        #expect(new.count == 1 && new != [old[0]])
        chat.receive(csv([(new[0], "6", "鸡饭")]), in: store)
        #expect(chat.timeline.untranscribedIDs.isEmpty && chat.candidateCount == 2)
        #expect(chat.openLineID == nil && !flow.waiting.isWaiting())
    }

    @Test func pastingTheSameAnswerTwiceAddsNothing() throws {
        _ = try note("鸡饭 5")
        chat.load(in: store)
        try choose(.otherAI)
        let answer = csv([(try codes()[0], "5", "鸡饭")])
        chat.receive(answer, in: store)
        chat.receive(answer, in: store)
        #expect(try pendingCount() == 1)
        if case .problems = kinds.last {} else { Issue.record("no reason") }
        #expect(chat.openLineID == nil)
    }

    @Test func reopeningWithinTheWaitingTimeBringsTheButtonsBack() async throws {
        _ = try note("鸡饭 5")
        chat.load(in: store)
        try choose(.otherAI)
        let reopened = ChatController(otherAI: flow, hasKey: { true })
        await reopened.recoverAndLoad(in: store)
        #expect(reopened.talk.map(\.kind) == [.copied] && reopened.isWaitingForAnswer)
        flow.waiting.end()
        let later = ChatController(otherAI: flow, hasKey: { true })
        await later.recoverAndLoad(in: store)
        #expect(later.talk.isEmpty)
    }
}
