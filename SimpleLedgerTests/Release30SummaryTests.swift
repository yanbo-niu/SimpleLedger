import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 4: summaries per currency and location; yesterday counts only.
@MainActor
struct Release30SummaryTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func entry(_ amount: String, _ currency: String, location: String, income: Bool = false,
                       category: TransactionCategory = .meal, date: Date = .now, in store: ModelContainer) throws {
        var draft = ManualTransactionDraft()
        draft.type = income ? .personalIncome : .personalExpense
        draft.category = income ? .otherIncome : category
        draft.currency = currency
        draft.location = location
        draft.amountText = amount
        draft.description = "记录"
        draft.date = date
        _ = try #require(try ManualTransactionSaver().save(draft, in: store))
    }

    private var month: DateInterval { FinancialSummaryCalendar.interval(for: .month, containing: .now) }

    @Test func eachCurrencyIsSummedOnItsOwnAndOnlyCurrenciesWithRecordsAppear() throws {
        let store = try container()
        try entry("4.12", "SGD", location: "SG", in: store)
        try entry("1480", "JPY", location: "JP", in: store)
        try entry("620", "JPY", location: "JP", category: .drinksAndSnacks, in: store)
        try entry("500", "SGD", location: "SG", income: true, in: store)
        let all = try FinancialSummaryReader.loadAll(in: store, interval: month)
        #expect(all.currencies == ["SGD", "JPY"])
        #expect(all.summary(for: "JPY")?.expenseCents == 210_000)
        #expect(all.summary(for: "SGD")?.expenseCents == 412 && all.summary(for: "SGD")?.incomeCents == 50_000)
        #expect(all.expenses.map(\.currency) == ["SGD", "JPY"])
        #expect(all.incomes.map(\.currency) == ["SGD"])
        #expect(all.expenseTransactionCount == 3)
        #expect(all.summary(for: "JPY")?.expenseCategories.map(\.category) == [.meal, .drinksAndSnacks])
        #expect(all.summary(for: "CNY") == nil)
    }

    @Test func locationFilterAnswersHowMuchThisTripCost() throws {
        let store = try container()
        try entry("4.12", "SGD", location: "SG", in: store)
        try entry("1480", "JPY", location: "JP", in: store)
        try entry("3", "SGD", location: "JP", in: store)
        let japan = try FinancialSummaryReader.loadAll(in: store, interval: month, location: "JP")
        #expect(japan.currencies == ["SGD", "JPY"])
        #expect(japan.summary(for: "SGD")?.expenseCents == 300)
        #expect(try FinancialSummaryReader.loadAll(in: store, interval: month, location: "TW").entries.isEmpty)
    }

    @Test func yesterdayReportsTheCountAndOneTotalPerCurrency() throws {
        let store = try container()
        let yesterday = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1, to: .now)!
        try entry("5.80", "SGD", location: "SG", date: yesterday, in: store)
        try entry("1000", "JPY", location: "JP", date: yesterday, in: store)
        let report = try DailySpendingReportReader.load(in: store, relativeTo: .now)
        #expect(report.state == .complete(expenseTransactionCount: 2,
                                          expenseByCurrency: ["SGD": 580, "JPY": 100_000]))
        #expect(HomeYesterdaySummary(report).title == "昨天 2 笔支出")
        let content = DailyNotificationContentBuilder.make(in: store, fireDate: .now)
        #expect(content.body == "昨天 2 笔支出。轻点查看明细。")
    }

    @Test func dayHeadersShowOneTotalPerCurrency() throws {
        let store = try container()
        try entry("2.60", "SGD", location: "SG", in: store)
        try entry("1480", "JPY", location: "JP", in: store)
        try entry("620", "JPY", location: "JP", in: store)
        let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
        let totals = LedgerPresentation.dayExpenses(rows)
        #expect(totals.map(\.currency) == ["SGD", "JPY"])
        #expect(totals.map(\.cents) == [260, 210_000])
    }

    @Test func categoryDetailFollowsTheTappedCurrencyAndLocation() throws {
        let store = try container()
        try entry("8", "SGD", location: "SG", in: store)
        try entry("85.50", "MYR", location: "MY", in: store)
        let route = CategoryRoute(income: false, category: .meal, range: .month, startDate: month.start,
                                  endDate: .now, currency: "MYR", location: "MY")
        let result = try CategoryDetailReader.load(route: route, interval: month, in: ModelContext(store))
        #expect(result.records.count == 1 && result.totalCents == 8_550)
    }

    @Test func savedMemosAndNewEntriesTakeTheCurrentLocation() throws {
        let store = try container()
        let settings = LocationSettings()
        settings.current = "TW"
        defer { settings.current = "SG" }
        #expect(ManualTransactionDraft().currency == "TWD")
        let recorder = RawEntryRecorder()
        recorder.input = "台北 早餐 85"
        _ = try recorder.save(in: store)
        #expect(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first?.locationCodeRaw == "TW")
    }
}
