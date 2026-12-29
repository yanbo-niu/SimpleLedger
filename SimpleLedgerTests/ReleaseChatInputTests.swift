import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import SimpleLedger

/// Beta 版：发送之后，屏幕上的输入框要马上变空。用真的输入框和键盘里还没确认的字（marked text）检查。
@MainActor
@Suite(.serialized)
final class ReleaseChatInputTests {
    private let store: ModelContainer
    private let chat: ChatController
    private let sentText = ChatSentText()
    private let window: UIWindow

    init() throws {
        store = try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                                   cloudKitDatabase: .none))
        let defaults = try #require(UserDefaults(suiteName: "chat-input-\(UUID())"))
        chat = ChatController(hasKey: { true }, transport: TransportReminder(store: TransportReminderStore(defaults: defaults),
                                                                             center: TestTransportReminderCenter()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: VStack { Spacer(); ChatInputBar(chat: chat, sentText: sentText) }
            .modelContainer(store))
        window.makeKeyAndVisible()
    }

    isolated deinit { window.isHidden = true }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    private func field() async throws -> UITextView {
        func find(_ view: UIView) -> UITextView? {
            (view as? UITextView) ?? view.subviews.lazy.compactMap(find).first
        }
        try await settle()
        let field = try #require(find(window))
        if !field.isFirstResponder { field.becomeFirstResponder() }
        try await settle()
        #expect(field.isFirstResponder)
        return field
    }

    // MARK: 发送

    /// How the last characters can reach the field in the turn of the tap.
    enum LastWords: CaseIterable { case none, inserted, confirmed, replacedByVoice, stillOpen, partlyOpen }

    private func write(_ words: LastWords, into field: UITextView) async throws {
        let end = NSRange(location: 3, length: 0)
        switch words {
        case .none:
            field.insertText("你好呀")
            try await settle()
        case .inserted:
            field.insertText("你好呀")
        case .confirmed:
            field.setMarkedText("nihaoya", selectedRange: NSRange(location: 7, length: 0))
            try await settle()
            field.insertText("你好呀")
        case .replacedByVoice:
            field.insertText("你好")
            try await settle()
            let all = try #require(field.textRange(from: field.beginningOfDocument, to: field.endOfDocument))
            field.replace(all, withText: "你好呀")
        case .stillOpen:
            field.setMarkedText("你好呀", selectedRange: end)
        case .partlyOpen:
            field.insertText("你好")
            try await settle()
            field.setMarkedText("呀", selectedRange: NSRange(location: 1, length: 0))
        }
    }

    private func send() { sentText.send(chat, in: store) }

    @Test(arguments: LastWords.allCases) func theFieldIsEmptyAtOnce(_ words: LastWords) async throws {
        let field = try await field()
        try await write(words, into: field)
        send()
        #expect(field.text.isEmpty && field.isFirstResponder)
        try await settle()
        #expect(field.text.isEmpty && field.isFirstResponder && chat.recorder.input.isEmpty)
        #expect(chat.timeline.messages.map(\.record.originalText) == ["你好呀"])
        // The next sentence starts from an empty field and is not touched.
        field.insertText("鸡饭 5")
        try await settle()
        #expect(field.text == "鸡饭 5" && chat.recorder.input == "鸡饭 5")
    }

    @Test func aRefusedSentenceStays() async throws {
        let field = try await field()
        // Transcribed meanwhile: the edit is refused and its text stays.
        field.insertText("鸡饭 5")
        send()
        try await settle()
        chat.start(.edit, on: try #require(chat.timeline.messages.first), in: store)
        chat.editText = "鸡饭 6"
        let context = ModelContext(store)
        for entry in try context.fetch(FetchDescriptor<RawEntry>()) { entry.status = .processing }
        try context.save()
        try await settle()
        send()
        #expect(chat.errorMessage != nil && chat.editText == "鸡饭 6")
        #expect(try await self.field().text == "鸡饭 6")
    }

    @Test func aReplyAndAPastedAnswerLeaveTheFieldToo() async throws {
        let field = try await field()
        field.insertText("鸡饭 5")
        send()
        chat.start(.reply, on: try #require(chat.timeline.messages.first), in: store)
        try await settle()
        let reply = try await self.field()
        reply.insertText("在学校")
        send()
        try await settle()
        #expect(reply.text.isEmpty && chat.recorder.input.isEmpty && chat.timeline.messages.count == 2)
        reply.insertText(OtherAIPrompt.marker)
        send()
        try await settle()
        #expect(reply.text.isEmpty && chat.recorder.input.isEmpty && chat.timeline.messages.count == 2)
    }

    @Test func anAnswerToAQuestionLeavesTheFieldToo() async throws {
        let context = ModelContext(store)
        let dbs = SGDAccount(name: "DBS", type: .bank, initialBalanceCents: 10_000, currencyCode: "SGD")
        let source = RawEntry(originalText: "鸡饭 9.5", status: .needsReview)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: LedgerClock.today, type: .personalExpense, category: .meal,
            transactionDescription: "鸡饭", actualAmountCents: -950, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: "鸡饭 9.5", ambiguities: [], currency: "SGD", secondCurrency: nil)
        let group = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: [candidate], ambiguities: [])
        context.insert(dbs)
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: group))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: group.id, sourceRawEntryID: source.id, position: 0))
        try context.save()
        chat.load(in: store)
        #expect(chat.question != nil)
        let field = try await field()
        field.insertText("DBS")
        send()
        try await settle()
        #expect(chat.question == nil && field.text.isEmpty && chat.recorder.input.isEmpty)
        #expect(chat.timeline.messages.count == 1)
    }
}
