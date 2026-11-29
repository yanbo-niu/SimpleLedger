import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0（2026-11-29）：未转录记录「按原文自己填」，不经过 AI。
@MainActor
struct Release30ManualFillTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private let savedAt = Date(timeIntervalSince1970: 1_795_000_000) // a fixed instant

    private func memo(_ text: String, status: RawEntryStatus = .notTranscribed,
                      in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: savedAt, status: status)
        context.insert(entry)
        try context.save()
        return RawEntrySourceSnapshot(entry)
    }

    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in lines.keys where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func record(_ id: UUID, in store: ModelContainer) throws -> RawEntryHistoryRecord {
        try #require(try RawEntryHistoryReader.load(in: store).first { $0.id == id })
    }

    private func transactions(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    @Test func expenseFromMemoGoesToLedgerAndMemoMovesToApproved() throws {
        let store = try container()
        let source = try memo("周末买了两本书 45.9 刷的银行卡2", in: store)
        var draft = ManualTransactionDraft()
        draft.date = LedgerTransaction.transactionCalendar.startOfDay(for: savedAt)
        draft.currency = "SGD"
        draft.amountText = "45.90"
        draft.category = .shopping
        draft.description = "买书"
        let id = try #require(try ManualTransactionSaver().save(draft, source: source, in: store))

        let posted = try transactions(store)
        #expect(posted.count == 1 && posted.first?.id == id)
        #expect(posted.first?.rawEntrySource == source)
        #expect(posted.first?.originalInput == source.originalText)
        let row = try record(source.id, in: store)
        #expect(row.filter == .approved)
        #expect(row.postedTransactionCount == 1)
        #expect(!row.canTranscribe)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        #expect(group.isCompleted && group.postedTransactionIDs == [id])
        #expect(group.candidates.first?.actualAmountCents == -4_590)
    }

    @Test func crossCurrencyExchangeFromMemoIsAlsoApproved() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "20"], in: store)
        let source = try memo("换了一万日元现金，卡上扣了 88", in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = dbs.id
        draft.to.groupID = cash.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("88")
        draft.setToAmount("10000")
        let id = try #require(try ExchangeSaver().save(draft, source: source, in: store))

        #expect(try transactions(store).first { $0.id == id }?.rawEntrySource == source)
        #expect(try record(source.id, in: store).filter == .approved)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        #expect(group.candidates.first?.type == .internalTransfer)
        #expect(group.candidates.first?.movements.count == 2)
    }

    @Test func memoAlreadyTakenByTranscriptionSavesNothing() throws {
        let store = try container()
        let source = try memo("奶茶 5.2 现金", status: .processing, in: store)
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "5.20"
        draft.description = "奶茶"
        #expect(throws: RawEntryManualPostingError.self) {
            try ManualTransactionSaver().save(draft, source: source, in: store)
        }
        #expect(try transactions(store).isEmpty)
        #expect(try record(source.id, in: store).filter == .untranscribed)
    }

    @Test func secondSaveFromTheSameMemoIsRefused() throws {
        let store = try container()
        let source = try memo("午饭 12", in: store)
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "12"
        draft.description = "午饭"
        _ = try #require(try ManualTransactionSaver().save(draft, source: source, in: store))
        #expect(throws: RawEntryManualPostingError.self) {
            try ManualTransactionSaver().save(draft, source: source, in: store)
        }
        #expect(try transactions(store).count == 1)
    }

    @Test func failedMemoCanStillBeFilledManually() throws {
        let store = try container()
        let source = try memo("打车 18", status: .failed, in: store)
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "18"
        draft.category = .transport
        draft.description = "打车"
        _ = try #require(try ManualTransactionSaver().save(draft, source: source, in: store))
        #expect(try record(source.id, in: store).filter == .approved)
    }
}
