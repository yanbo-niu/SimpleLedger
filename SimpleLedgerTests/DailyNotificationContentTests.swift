import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// The daily notification text describes the Singapore day before it fires.
@MainActor
struct DailyNotificationContentTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private var fire: Date { date("2026-11-04T08:00:00+08:00") }
    private var yesterday: Date { date("2026-11-03T12:00:00+08:00") }

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func insert(_ cents: Int64, in context: ModelContext) throws {
        let record = LedgerTransaction(transactionDate: yesterday,
            type: cents < 0 ? .personalExpense : .personalIncome,
            category: cents < 0 ? .meal : .otherIncome,
            transactionDescription: "通知文案测试", amountCents: 1, originalInput: "原文")
        try record.setFinancials(.init(actualAmountCents: cents, movements: [], paymentMethod: cents < 0 ? .rmb : nil),
                                 state: .approved)
        context.insert(record)
    }

    @Test func noRecordsAsksToCatchUp() throws {
        let content = DailyNotificationContentBuilder.make(in: try container(), fireDate: fire)
        #expect(content.title == "昨日支出")
        #expect(content.body == "昨天无支出。如有遗漏，可现在补记。")
    }

    /// 2.10: same wording as the home row — expenses only, income not mentioned.
    @Test func approvedRecordsShowExpenseCountAndTotal() throws {
        let store = try container()
        let context = ModelContext(store)
        try insert(-5000, in: context)
        try insert(-580, in: context)
        try insert(1000, in: context)
        try context.save()
        let content = DailyNotificationContentBuilder.make(in: store, fireDate: fire)
        #expect(content.body == "昨天 2 笔支出，共 SGD 55.80。轻点查看明细。")
        let income = try container()
        let incomeContext = ModelContext(income)
        try insert(2000, in: incomeContext)
        try incomeContext.save()
        #expect(DailyNotificationContentBuilder.make(in: income, fireDate: fire).body
            == "昨天无支出。如有遗漏，可现在补记。")
    }

    @Test func unfinishedRecordsComeFirst() throws {
        let store = try container()
        let context = ModelContext(store)
        try insert(-580, in: context)
        context.insert(RawEntry(originalText: "午饭5.80", createdAt: yesterday))
        context.insert(RawEntry(originalText: "咖啡3", createdAt: yesterday))
        try context.save()
        let content = DailyNotificationContentBuilder.make(in: store, fireDate: fire)
        #expect(content.body == "昨天有 2 条记录尚未转录或确认，请及时处理，以确保统计准确。")
    }
}
