import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Beta 版聊天界面 阶段 1：界面选择、聊天内容的读取和排列、同意／改一笔。
@MainActor
struct ReleaseChatTests {
    private let start = Date(timeIntervalSince1970: 1_798_300_800) // 2026-12-27 00:00 (Asia/Singapore)

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    @discardableResult
    private func note(_ text: String, minutes: Double, status: RawEntryStatus = .notTranscribed, error: String? = nil,
                      in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: start.addingTimeInterval(minutes * 60), status: status,
                             errorMessage: error)
        context.insert(entry)
        try context.save()
        return entry.id
    }

    /// An original with results waiting for 同意; a nil amount is missing.
    @discardableResult
    private func pending(_ text: String, amounts: [Int64?], account: UUID? = nil, minutes: Double,
                         in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let source = RawEntry(originalText: text, createdAt: start.addingTimeInterval(minutes * 60), status: .needsReview)
        let candidates = amounts.enumerated().map { index, amount in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: start, type: .personalExpense, category: .meal,
                transactionDescription: "\(text) \(index)", actualAmountCents: amount,
                amountBasis: amount == nil ? .unknown : .sgd, paymentMethod: account == nil ? nil : .sgdAccount,
                movements: account.map { [ParsedAccountMovement(accountID: $0, deltaCents: amount)] } ?? [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: text,
                ambiguities: amount == nil ? [CandidateIssueText.needsAmount] : [], currency: "SGD")
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: candidates,
                                          ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (index, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return source.id
    }

    private func records(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    /// "day", "message", "posted 2", "card" in order.
    private func shape(_ timeline: ChatTimeline) -> [String] {
        timeline.items(today: start).map {
            switch $0 {
            case .day: "day"
            case .message: "message"
            case .posted(_, let postings): "posted \(postings.count)"
            case .card: "card"
            case .talk: "talk"
            case .question: "question"
            }
        }
    }

    // MARK: 界面

    @Test func interfaceDefaultsToClassicAndIsRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: "chat-\(UUID())"))
        #expect(InterfaceSettings(defaults: defaults).style == .classic)
        InterfaceSettings(defaults: defaults).style = .beta
        #expect(defaults.string(forKey: "interface.style") == "beta")
        #expect(InterfaceSettings(defaults: defaults).style == .beta)
        defaults.set("future", forKey: "interface.style")
        #expect(InterfaceSettings(defaults: defaults).style == .classic)
    }

    // MARK: Timeline

    @Test func anEmptyChatShowsOnlyToday() throws {
        let timeline = try ChatTimelineReader.load(limit: 40, in: container())
        #expect(shape(timeline) == ["day"])
        #expect(!timeline.hasOlder && timeline.untranscribedIDs.isEmpty)
    }

    @Test func pagesFromTheNewestAndCountsEveryUntranscribedNote() throws {
        let store = try container()
        let ids = try (0..<7).map { try note("第 \($0) 条", minutes: Double($0), in: store) }
        let failed = try note("失败", minutes: 8, status: .failed, error: "请求失败。", in: store)
        try note("转录中", minutes: 9, status: .processing, in: store)
        let page = try ChatTimelineReader.load(limit: 3, in: store)
        #expect(page.messages.map(\.record.originalText) == ["第 6 条", "失败", "转录中"])
        #expect(page.hasOlder)
        #expect(page.untranscribedIDs == Set(ids + [failed]))
        #expect(page.messages.map(\.isUntranscribed) == [true, true, true])
        #expect(page.messages.map { $0.failure != nil } == [false, true, false])
        #expect(try !ChatTimelineReader.load(limit: 9, in: store).hasOlder)
    }

    /// Page after page gives the same chat as reading it all at once, also
    /// when notes saved at the same instant fall on both sides of a page.
    @Test func olderPagesAddUpWithoutGapsOrRepeats() throws {
        let store = try container()
        let context = ModelContext(store)
        let now = Date.now
        for index in 0..<100 {
            context.insert(RawEntry(originalText: "n\(index)", createdAt: now.addingTimeInterval(-Double(index / 7) * 40_000)))
        }
        try context.save()
        let all = try ChatTimelineReader.load(limit: 200, in: store)
        var paged = try ChatTimelineReader.load(limit: ChatTimelineReader.pageSize, in: store)
        while paged.hasOlder { try ChatTimelineReader.addOlder(to: &paged, in: store) }
        #expect(paged.messages.count == 100)
        #expect(Set(paged.messages.map(\.id)) == Set(all.messages.map(\.id)))
        #expect(paged.messages.map(\.record.createdAt) == all.messages.map(\.record.createdAt))
        #expect(paged.sections().map(\.id) == all.sections().map(\.id))
        #expect(all.sections().flatMap(\.items).map(\.id) == all.items().map(\.id))
    }

    @Test func theCardFollowsItsNewestNoteAndIsNeverOutOfReach() throws {
        let store = try container()
        try pending("午饭", amounts: [-950], minutes: 1, in: store)
        try pending("水果", amounts: [-680], minutes: 2, in: store)
        try note("奶茶", minutes: 3, in: store)
        #expect(try shape(ChatTimelineReader.load(limit: 40, in: store)) == ["day", "message", "message", "card", "message"])
        #expect(try shape(ChatTimelineReader.load(limit: 1, in: store)) == ["day", "message", "card"])
    }

    /// The same classification as 经典版's history page.
    @Test func agreesWithTheHistoryPage() throws {
        let store = try container()
        try note("新的", minutes: 1, in: store)
        try note("旧转录", minutes: 2, status: .succeeded, in: store)
        try pending("待确认", amounts: [-100], minutes: 3, in: store)
        let done = try pending("已入账", amounts: [-200], minutes: 4, in: store)
        let review = PendingReviewController()
        review.load(sourceIDs: [done], in: store)
        review.confirm(review.groups, in: store)
        let history = try RawEntryHistoryReader.load(in: store)
        let chat = try ChatTimelineReader.load(limit: 40, in: store)
        for message in chat.messages {
            let old = try #require(history.first { $0.id == message.id })
            #expect(message.record.filter == old.filter && message.record.canTranscribe == old.canTranscribe)
        }
        #expect(chat.untranscribedIDs == Set(history.filter(\.canTranscribe).map(\.id)))
    }

    // MARK: 同意

    @Test func agreeingPostsTogetherUndoReturnsTheCardAndTheLedgerIsFollowed() throws {
        let store = try container()
        try pending("午饭", amounts: [-950, -450], minutes: 1, in: store)
        try pending("水果", amounts: [-680], minutes: 2, in: store)
        let chat = ChatController()
        chat.load(in: store)
        #expect(chat.candidateCount == 3)
        #expect(try records(store).isEmpty)
        chat.agree(in: store)
        #expect(try records(store).count == 3)
        #expect(shape(chat.timeline) == ["day", "message", "message", "posted 3"])

        chat.undo(in: store)
        #expect(try records(store).isEmpty)
        #expect(shape(chat.timeline).last == "card")

        chat.agree(in: store)
        let context = ModelContext(store)
        try context.fetch(LedgerTransaction.ledgerFetchDescriptor).filter { $0.actualAmountCents == -680 }
            .forEach(context.delete)
        try context.save()
        chat.load(in: store)
        #expect(shape(chat.timeline) == ["day", "message", "message", "posted 2"])
    }

    @Test func whatCannotBePostedStaysWithItsReason() throws {
        let store = try container()
        let context = ModelContext(store)
        let account = SGDAccount(name: "DBS", type: .bank, initialBalanceCents: 1_000, currencyCode: "SGD")
        context.insert(account)
        try context.save()
        // Each fits alone; together the second would go below zero.
        try pending("午饭", amounts: [-800], account: account.id, minutes: 1, in: store)
        let second = try pending("晚饭", amounts: [-700], account: account.id, minutes: 2, in: store)
        let missing = try pending("火锅", amounts: [nil], minutes: 3, in: store)
        let chat = ChatController()
        chat.load(in: store)
        #expect(chat.agreeable.count == 2)
        chat.agree(in: store)
        #expect(try records(store).map(\.actualAmountCents) == [-800])
        #expect(Set(chat.review.groups.map(\.sourceID)) == [second, missing])
        #expect(chat.review.failures[second]?.isEmpty == false)
        #expect(chat.review.failures[missing] == nil)
        // 同意 can be tried again, e.g. after more money is recorded.
        #expect(chat.agreeable.map(\.sourceID) == [second])
    }

    @Test func aNoteWithoutRecordsIsNeverClosedByAgreeing() throws {
        let store = try container()
        try pending("你好", amounts: [], minutes: 1, in: store)
        let chat = ChatController()
        chat.load(in: store)
        chat.agree(in: store)
        #expect(chat.review.groups.count == 1)
        chat.closeWithoutPosting(try #require(chat.review.groups.first), in: store)
        #expect(chat.review.groups.isEmpty && chat.timeline.messages.first?.record.completedWithoutPosting == true)
        #expect(try records(store).isEmpty)
    }

    // MARK: 改一笔

    @Test func correctingOneRecordChangesOnlyThatField() throws {
        let store = try container()
        let context = ModelContext(store)
        let account = SGDAccount(name: "DBS", type: .bank, initialBalanceCents: 100_000, currencyCode: "SGD")
        context.insert(account)
        try context.save()
        try pending("午饭", amounts: [-950, -450], minutes: 1, in: store)
        let chat = ChatController()
        chat.load(in: store)
        chat.disagree()
        var group = try #require(chat.review.groups.first)
        chat.pick(group.snapshot.candidates[0], in: group)
        let target = try #require(chat.fixTarget)

        chat.choose(.amount)
        #expect(chat.isTypingFix && !chat.canSendFix)
        chat.fixText = "abc"
        chat.sendFix(in: store)
        #expect(chat.review.errorMessage != nil && chat.fixText == "abc" && chat.fixField == .amount)
        chat.review.errorMessage = nil
        chat.fixText = "12.5"
        chat.sendFix(in: store)
        #expect(chat.candidate(target)?.actualAmountCents == -1_250 && chat.fixField == nil)

        chat.choose(account: account.id, in: store)
        chat.choose(category: .groceries, in: store)
        let yesterday = start.addingTimeInterval(-86_400)
        chat.choose(date: yesterday, in: store)
        chat.choose(.description)
        chat.fixText = "鸡饭"
        chat.sendFix(in: store)
        let changed = try #require(chat.candidate(target))
        #expect(changed.movements.map(\.accountID) == [account.id] && changed.movements.map(\.deltaCents) == [-1_250])
        #expect(changed.category == .groceries && changed.transactionDate == yesterday)
        #expect(changed.transactionDescription == "鸡饭")
        group = try #require(chat.review.groups.first)
        #expect(group.isApprovable && group.snapshot.candidates[1].actualAmountCents == -450)
        #expect(try records(store).isEmpty)

        chat.askToRemoveRecord()
        #expect(chat.isConfirmingRemoval)
        chat.remove(try #require(chat.removal), in: store)
        #expect(chat.candidateCount == 1 && chat.fixTarget == nil && chat.isFixing)
        chat.endFixing()
        #expect(!chat.isFixing)
    }
}
