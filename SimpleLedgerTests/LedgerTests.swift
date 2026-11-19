import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct LedgerTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func date(_ text: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: text))
    }

    private func record(
        id: UUID = UUID(), date: Date, type: TransactionType = .personalExpense,
        amount: Int64 = 580, createdAt: Date = .now
    ) -> LedgerTransaction {
        LedgerTransaction(
            id: id, transactionDate: date, type: type,
            category: type == .personalIncome ? .familyTransfer : .meal,
            transactionDescription: "交易", amountCents: amount,
            originalInput: "原始输入", createdAt: createdAt
        )
    }

    @Test func singaporeDaysAndChineseHeadersAreNewestFirst() throws {
        let beforeMidnight = record(date: try date("2026-11-01T15:59:59Z"))
        let afterMidnight = record(date: try date("2026-11-01T16:00:00Z"))
        let sameSingaporeDay = record(date: try date("2026-11-02T15:59:59Z"))
        let groups = LedgerPresentation.groups([beforeMidnight, sameSingaporeDay, afterMidnight])
        #expect(groups.count == 2)
        #expect(groups.map { LedgerPresentation.dateTitle($0.date) } == ["2026年11月2日", "2026年11月1日"])
        #expect(groups[0].date == (try date("2026-11-01T16:00:00Z")))
        #expect(Set(groups[0].transactions.map(\.id)) == Set([afterMidnight.id, sameSingaporeDay.id]))
        #expect(groups[1].transactions.map(\.id) == [beforeMidnight.id])
        #expect(LedgerPresentation.groups([]).isEmpty)
    }

    @Test func sameDayOrderUsesCreationDateThenStableID() throws {
        let day = try date("2026-11-02T00:00:00Z")
        let created = try date("2026-11-02T01:00:00Z")
        let lowerID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let higherID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let lower = record(id: lowerID, date: day, createdAt: created)
        let higher = record(id: higherID, date: day, createdAt: created)
        let newest = record(date: day, createdAt: created.addingTimeInterval(1))
        let expected = [newest.id, lowerID, higherID]
        #expect(LedgerPresentation.groups([higher, newest, lower])[0].transactions.map(\.id) == expected)
        #expect(LedgerPresentation.groups([lower, higher, newest])[0].transactions.map(\.id) == expected)
    }

    @Test func allTypesHaveExactAmountsAndDistinctLabels() {
        let examples: [(TransactionType, Int64, String, String)] = [
            (.personalExpense, 580, "-SGD 5.80", "个人支出"),
            (.personalIncome, 1250, "+SGD 12.50", "个人收入"),
            (.nonPersonalPayment, 580, "SGD 5.80", "非个人收付"),
            (.internalTransfer, 1_234_500, "SGD 12,345.00", "兑换／转账"),
            (.balanceAdjustment, -580, "-SGD 5.80", "余额调整"),
            (.balanceAdjustment, 580, "+SGD 5.80", "余额调整"),
            (.personalIncome, Int64.max, "+SGD 92,233,720,368,547,758.07", "个人收入"),
            (.balanceAdjustment, Int64.min, "-SGD 92,233,720,368,547,758.08", "余额调整")
        ]
        for (type, cents, expectedAmount, expectedType) in examples {
            let transaction = record(date: .now, type: type, amount: cents)
            #expect(LedgerPresentation.amountText(for: transaction) == expectedAmount)
            #expect(LedgerPresentation.typeName(type) == expectedType)
        }
    }

    @Test func ledgerQueryReadsPersistedDatesInDescendingOrder() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let older = record(date: try date("2026-11-01T00:00:00Z"))
        let newer = record(date: try date("2026-11-02T00:00:00Z"))
        context.insert(older)
        context.insert(newer)
        try context.save()
        let unsaved = record(date: try date("2026-11-03T00:00:00Z"))
        context.insert(unsaved)
        let fetched = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
        #expect(fetched.map(\.id) == [newer.id, older.id])
        #expect(Set(fetched.map(\.id)).count == fetched.count)
        context.rollback()
    }

    @Test func editorDraftIsLoadedFreshByStableID() throws {
        let store = try container()
        let context = ModelContext(store)
        let transaction = record(date: try date("2026-11-01T00:00:00Z"))
        context.insert(transaction)
        let unsupported = record(date: .now, type: .internalTransfer)
        context.insert(unsupported)
        try context.save()
        var draft = try LedgerReader.loadDraft(id: transaction.id, in: store)
        #expect(draft.amountText == "5.80")
        draft.amountText = "8.50"
        draft.description = "已更新"
        draft.category = .transport
        draft.merchantOrLocation = "地铁站"
        draft.notes = "保留备注"
        #expect(try TransactionEditor().update(id: transaction.id, draft: draft, in: store))
        let fresh = try LedgerReader.loadDraft(id: transaction.id, in: store)
        #expect(fresh.amountText == "8.50")
        #expect(fresh.description == "已更新")
        #expect(fresh.category == .transport)
        #expect(fresh.merchantOrLocation == "地铁站")
        #expect(fresh.notes == "保留备注")
        #expect(throws: (any Error).self) { try LedgerReader.loadDraft(id: UUID(), in: store) }
        #expect(throws: (any Error).self) { try LedgerReader.loadDraft(id: unsupported.id, in: store) }
    }

    @Test func dateEditRegroupsAndDeletionRemainsAfterDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.store")
        var keptID: UUID?
        do {
            let store = try container(at: url)
            var first = ManualTransactionDraft()
            first.date = try date("2026-11-01T00:00:00Z")
            first.description = "移动日期"
            first.amountText = "5.80"
            let firstID = try #require(try ManualTransactionSaver().save(first, in: store))
            var second = first
            second.date = try date("2026-11-02T00:00:00Z")
            second.description = "稍后删除"
            let secondID = try #require(try ManualTransactionSaver().save(second, in: store))
            first.date = try date("2026-11-03T00:00:00Z")
            first.amountText = "8.50"
            #expect(try TransactionEditor().update(id: firstID, draft: first, in: store))
            let context = ModelContext(store)
            let groups = LedgerPresentation.groups(try context.fetch(LedgerTransaction.ledgerFetchDescriptor))
            #expect(groups.map { LedgerPresentation.dateTitle($0.date) } == ["2026年11月3日", "2026年11月2日"])
            #expect(groups[0].transactions.map(\.id) == [firstID])
            #expect(groups[1].transactions.map(\.id) == [secondID])
            #expect(try TransactionEditor().delete(id: secondID, in: store))
            keptID = firstID
        }
        let reopened = try container(at: url)
        let context = ModelContext(reopened)
        let groups = LedgerPresentation.groups(try context.fetch(LedgerTransaction.ledgerFetchDescriptor))
        #expect(groups.count == 1)
        #expect(LedgerPresentation.dateTitle(groups[0].date) == "2026年11月3日")
        #expect(groups[0].transactions.count == 1)
        #expect(groups[0].transactions.first?.id == keptID)
        #expect(groups[0].transactions.first?.amountCents == 850)
    }
}
