import SwiftUI

/// 账本 in Beta 版 (screen 20): totals, 待补充的消费, 外币往来 and the categories as sections
/// of the page's list. Everything shown was calculated by the caller.
struct LedgerBetaSections: View {
    let summaries: CurrencySummaries
    /// "12月27日"
    let dateText: String
    let foreignPending: Int
    /// Purchases of all dates whose actual charge is not filled in yet.
    let awaitingCharges: Int
    /// The currency the categories are shown in.
    let currency: String
    let isDisabled: Bool
    let chooseCurrency: (String) -> Void
    let openCategory: (_ total: FinancialCategoryTotal, _ income: Bool) -> Void

    var body: some View {
        totals
        AwaitingChargesEntryRow(count: awaitingCharges)
        ForeignActivityEntryRow(pendingCount: foreignPending)
        let summary = summaries.summary(for: currency)
        categories(String(localized: "支出分类"), totals: summary?.expenseCategories ?? [], income: false,
                   empty: String(localized: "暂无支出"), choices: summaries.currencies)
        if let incomes = summary?.incomeCategories, !incomes.isEmpty {
            categories(String(localized: "收入分类"), totals: incomes, income: true, empty: "", choices: [])
        }
    }

    private var totals: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("个人支出").accessibilityIdentifier("summaryPeriodTitle")
                    Spacer()
                    Text(verbatim: dateText).accessibilityIdentifier("summaryRangeText")
                }
                .chatFont(16).foregroundStyle(ChatStyle.note)
                let expenses = summaries.expenses.map { ($0.currency, $0.summary.expenseCents) }
                if expenses.isEmpty {
                    Text("暂无支出").chatFont(24, .medium).foregroundStyle(ChatStyle.note)
                        .accessibilityIdentifier("summaryExpenseEmpty")
                }
                ForEach(Array(expenses.enumerated()), id: \.element.0) { index, total in
                    BetaTotal(currency: total.0, number: Money.grouped(total.1, currency: total.0), size: index == 0 ? 48 : 26)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("个人支出")
                        .accessibilityValue(Money.display(total.1, currency: total.0))
                        .accessibilityIdentifier("summaryExpense-" + total.0)
                }
                incomes.padding(.top, 14)
            }
            .listRowSeparator(.hidden)
            .betaRowSpacing(top: 4, bottom: 14)
        } footer: {
            if !summaries.excludedTransactionIDs.isEmpty {
                Text("本期另有 \(summaries.excludedTransactionIDs.count) 笔待核对的交易未计入。").pageNote()
            }
        }
    }

    private var incomes: some View {
        let totals = summaries.incomes.map { ($0.currency, $0.summary.incomeCents) }
        return HStack(alignment: .firstTextBaseline) {
            Text("个人收入").chatFont(16).foregroundStyle(ChatStyle.note)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if totals.isEmpty {
                    Text("暂无收入").chatFont(16).foregroundStyle(ChatStyle.note)
                        .accessibilityIdentifier("summaryIncomeEmpty")
                }
                ForEach(totals, id: \.0) { code, cents in
                    BetaTotal(currency: code, number: (cents > 0 ? "+" : "") + Money.grouped(cents, currency: code), size: 18,
                              color: cents > 0 ? ChatStyle.income : ChatStyle.text)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("个人收入")
                        .accessibilityValue(Money.displaySigned(cents, currency: code))
                        .accessibilityIdentifier("summaryIncome-" + code)
                }
            }
        }
    }

    private func categories(_ title: String, totals: [FinancialCategoryTotal], income: Bool, empty: String,
                            choices: [String]) -> some View {
        let prefix = income ? "summaryIncomeCategory" : "summaryExpenseCategory"
        return Section {
            if totals.isEmpty {
                Text(empty).foregroundStyle(ChatStyle.note).accessibilityIdentifier(prefix + "Empty")
            }
            ForEach(totals) { total in
                let name = total.category?.localizedName ?? String(localized: "未分类")
                Button { openCategory(total, income) } label: {
                    HStack {
                        Text(verbatim: name).chatFont(17).foregroundStyle(ChatStyle.text)
                        Spacer(minLength: 8)
                        ChatAmount(currency: currency, number: Money.unsignedGrouped(total.amountCents, currency: currency), size: 18,
                                   isIncome: income && total.amountCents > 0)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .listRowSeparator(.hidden)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue(Money.display(total.amountCents, currency: currency))
                .accessibilityHint("查看该分类明细")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("\(prefix)-\(total.id)")
            }
        } header: {
            BetaSectionTitle(title: title) {
                if choices.count > 1 {
                    BetaTabs(items: choices.map { .init(value: $0, title: $0, id: "summaryCurrency-\($0)") },
                             selection: Binding(get: { currency }, set: chooseCurrency), isSpread: false, size: 15)
                        .fixedSize()
                        .disabled(isDisabled)
                }
            }
        }
    }
}

/// 搜索 in Beta 版 (screen 21): its own field instead of the navigation bar.
struct LedgerBetaSearchField: View {
    @Binding var text: String
    let cancel: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(ChatStyle.note).accessibilityHidden(true)
                TextField("搜内容、商家或金额", text: $text)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ledgerSearchField")
                if !text.isEmpty {
                    Button("清空", systemImage: "xmark.circle.fill") { text = "" }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(ChatStyle.note)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .overlay { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) }
            Button("取消", action: cancel)
                .foregroundStyle(ChatStyle.text)
                .frame(minHeight: 44)
                .accessibilityIdentifier("ledgerSearchCancel")
        }
        .chatFont(17)
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 6, leading: 20, bottom: 8, trailing: 20))
        .background(ChatStyle.background)
        .onAppear { isFocused = true }
    }
}
