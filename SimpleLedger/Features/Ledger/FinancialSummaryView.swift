import SwiftData
import SwiftUI

private enum SummaryScope {
    case day, month, year, custom

    var period: FinancialSummaryPeriod? {
        switch self {
        case .day: .day
        case .month: .month
        case .year: .year
        case .custom: nil
        }
    }

    var dateLabel: String {
        switch self {
        case .day, .custom: "日期"
        case .month: "月份内日期"
        case .year: "年份内日期"
        }
    }
}

struct FinancialSummaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var scope: SummaryScope = .day
    @State private var selectedDate = Date.now
    @State private var startDate = Date.now
    @State private var endDate = Date.now
    @State private var summary: FinancialSummary?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Picker("汇总范围", selection: $scope) {
                    Text("每日").tag(SummaryScope.day)
                    Text("每月").tag(SummaryScope.month)
                    Text("每年").tag(SummaryScope.year)
                    Text("自定义").tag(SummaryScope.custom)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("summaryPeriod")

                if scope == .custom {
                    dateField("开始日期", selection: $startDate, id: "summaryStartDate")
                    dateField("结束日期", selection: $endDate, id: "summaryEndDate")
                } else {
                    dateField(scope.dateLabel, selection: $selectedDate, id: "summaryDate")
                }
                HStack {
                    Button("昨天", action: showPreviousDay)
                        .accessibilityIdentifier("summaryYesterday")
                    Spacer()
                    Button("今天") {
                        scope = .day
                        selectedDate = .now
                        load()
                    }
                    .accessibilityIdentifier("summaryToday")
                }
                .buttonStyle(.borderless)
            } footer: {
                if scope == .month {
                    Text("选择该月任意一天，汇总整个自然月。")
                } else if scope == .year {
                    Text("选择该年任意一天，汇总整个自然年。")
                } else if scope == .custom {
                    Text("包含开始和结束日期当天，按新加坡自然日统计。")
                }
            }

            if let summary {
                Section {
                    valueRow("个人支出", value: money(summary.expenseCents), id: "summaryExpense")
                    valueRow("个人收入", value: money(summary.incomeCents), id: "summaryIncome")
                    valueRow("净收支", value: money(summary.netCents), id: "summaryNet")
                    valueRow("个人支出笔数", value: "\(summary.expenseTransactionCount) 笔",
                             id: "summaryExpenseCount")
                    valueRow("个人收入笔数", value: "\(summary.incomeTransactionCount) 笔",
                             id: "summaryIncomeCount")
                    valueRow("个人收支总笔数", value: "\(summary.personalTransactionCount) 笔",
                             id: "summaryPersonalCount")
                } header: {
                    Text(periodTitle(summary.interval))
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
        .onChange(of: startDate) { _, _ in load() }
        .onChange(of: endDate) { _, _ in load() }
        .onChange(of: scope) { _, _ in load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
    }

    @ViewBuilder
    private func dateField(_ title: String, selection: Binding<Date>, id: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            // A compact picker's full Chinese date can exceed a narrow row at
            // accessibility sizes. Native date wheels keep each component
            // selectable while the separate title retains the chosen text size.
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .accessibilityIdentifier(id + "Label")
                DatePicker(title, selection: selection, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .accessibilityIdentifier(id)
            }
        } else {
            DatePicker(title, selection: selection, displayedComponents: .date)
                .accessibilityIdentifier(id)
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

    private func periodTitle(_ interval: DateInterval) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        switch scope {
        case .day, .custom: formatter.dateFormat = "yyyy年M月d日"
        case .month: formatter.dateFormat = "yyyy年M月"
        case .year: formatter.dateFormat = "yyyy年"
        }
        let start = formatter.string(from: interval.start)
        if scope == .custom {
            let lastDay = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1,
                                                                     to: interval.end)!
            return "\(start) 至 \(formatter.string(from: lastDay))（含首尾）"
        }
        return start
    }

    private func load() {
        do {
            if let period = scope.period {
                summary = try FinancialSummaryReader.load(in: modelContext.container, period: period,
                                                           containing: selectedDate)
            } else {
                summary = try FinancialSummaryReader.load(in: modelContext.container,
                                                           startDate: startDate, endDate: endDate)
            }
            errorMessage = nil
        } catch {
            summary = nil
            errorMessage = error.localizedDescription
        }
    }

    private func showPreviousDay() {
        scope = .day
        selectedDate = FinancialSummaryCalendar.previousDay(relativeTo: .now).start
        load()
    }
}
