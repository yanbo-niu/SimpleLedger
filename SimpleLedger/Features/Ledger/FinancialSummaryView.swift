import SwiftData
import SwiftUI

struct FinancialSummaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var period: FinancialSummaryPeriod = .day
    @State private var selectedDate = Date.now
    @State private var summary: FinancialSummary?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Picker("汇总范围", selection: $period) {
                    Text("每日").tag(FinancialSummaryPeriod.day)
                    Text("每月").tag(FinancialSummaryPeriod.month)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("summaryPeriod")

                DatePicker(period == .day ? "日期" : "月份内日期",
                           selection: $selectedDate, displayedComponents: .date)
                    .accessibilityIdentifier("summaryDate")
                HStack {
                    Button("昨天", action: showPreviousDay)
                        .accessibilityIdentifier("summaryYesterday")
                    Spacer()
                    Button("今天") {
                        period = .day
                        selectedDate = .now
                    }
                    .accessibilityIdentifier("summaryToday")
                }
                .buttonStyle(.borderless)
            } footer: {
                if period == .month {
                    Text("选择该月任意一天，汇总整个自然月。")
                }
            }

            if let summary {
                Section {
                    valueRow("个人支出", value: money(summary.expenseCents), id: "summaryExpense")
                    valueRow("个人收入", value: money(summary.incomeCents), id: "summaryIncome")
                    valueRow("净收支", value: money(summary.netCents), id: "summaryNet")
                    valueRow("个人支出笔数", value: "\(summary.expenseTransactionCount) 笔",
                             id: "summaryExpenseCount")
                } header: {
                    Text(periodTitle(summary.interval.start))
                        .textCase(nil)
                        .accessibilityIdentifier("summaryPeriodTitle")
                } footer: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("按新加坡时间（Asia/Singapore）统计。")
                        Text("仅统计已批准有效正式交易，未转录／待确认不计入。")
                        if !summary.excludedTransactionIDs.isEmpty {
                            Text("本期另有 \(summary.excludedTransactionIDs.count) 笔未确认或待复核账目未计入，请在账本核对。")
                        }
                    }
                }

                categorySection("支出分类", totals: summary.expenseCategories, prefix: "summaryExpenseCategory")
                categorySection("收入分类", totals: summary.incomeCategories, prefix: "summaryIncomeCategory")
            } else if let errorMessage {
                Section("汇总暂不可用") {
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                    Button("重试汇总", action: load)
                        .accessibilityIdentifier("summaryRetry")
                }
            }
        }
        .navigationTitle("收支汇总")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
        .onAppear(perform: load)
        .onChange(of: selectedDate) { _, _ in load() }
        .onChange(of: period) { _, _ in load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
    }

    private func categorySection(_ title: String, totals: [FinancialCategoryTotal], prefix: String) -> some View {
        Section(title) {
            if totals.isEmpty {
                Text("暂无已批准的个人收支")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(totals) { total in
                    valueRow(total.category?.displayName ?? "未分类", value: money(total.amountCents),
                             id: "\(prefix)-\(total.id)")
                }
            }
        }
    }

    private func valueRow(_ title: String, value: String, id: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).fixedSize()
                Spacer(minLength: 12)
                Text(value).monospacedDigit().fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                Text(value).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    private func money(_ cents: Int64) -> String {
        "SGD \(SGDAmount.formatted(cents))"
    }

    private func periodTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = period == .day ? "yyyy年M月d日" : "yyyy年M月"
        return formatter.string(from: date)
    }

    private func load() {
        do {
            summary = try FinancialSummaryReader.load(in: modelContext.container, period: period,
                                                       containing: selectedDate)
            errorMessage = nil
        } catch {
            summary = nil
            errorMessage = error.localizedDescription
        }
    }

    private func showPreviousDay() {
        period = .day
        selectedDate = FinancialSummaryCalendar.previousDay(relativeTo: .now).start
        load()
    }
}
